// QOA decoder (qoaformat.org, specification 1.1), stereo, 48 kHz.
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Takes a .qoa file as 32 bit words, the first byte of the file in bits 31:24,
// and gives one stereo frame at a time.  One multiplier (a DSP block) is used
// four times a sample; the filter's history and weights are in distributed
// memory; no block RAM.  A stereo frame takes about 18 clocks, so at 74.25 MHz
// and 48 kHz (1547 clocks a frame) the decoder is idle almost always.
//
// Weights are held in 18 bits and saturate there.  A frame header stores them
// in 16, and this project's encoder never lets them leave 16, so on its files
// (and any whose weights stay inside 18 bits) the result is the specification's.
//
// Pulse reset to start a file.  A file that is not stereo 48 kHz QOA, or whose
// frame headers do not fit together, sets "error" and stops: frame headers are
// all that can be checked (slices carry no check of their own).
module qoa_decoder (
    input  wire        clk,
    input  wire        reset,

    input  wire [31:0] in_data,
    input  wire        in_valid,
    output wire        in_ready,     // the word is taken when valid and ready

    output reg         out_valid,
    output reg  [15:0] left,
    output reg  [15:0] right,
    input  wire        out_take,     // pulse: the frame has been used

    output wire        done,         // every sample decoded and taken
    output reg  [2:0]  error         // 0 none, 1 file header, 2 frame header,
);                                   // 3 frame length
    localparam [3:0] S_MAGIC = 4'd0, S_COUNT = 4'd1, S_FRAME0 = 4'd2,
                     S_FRAME1 = 4'd3, S_LMS = 4'd4, S_LMS2 = 4'd5,
                     S_SLICE = 4'd6, S_SAMPLE = 4'd7, S_MAC = 4'd8,
                     S_FINISH = 4'd9, S_OUT = 4'd10, S_END = 4'd11,
                     S_ERROR = 4'd12;
    reg [3:0] state;

    reg [31:0] remaining;            // samples per channel still to decode
    reg [12:0] frame_left;           // ... of those in this frame
    reg [15:0] frame_bytes;          // fsize less what has been taken
    reg [31:0] gather;               // an LMS word while its halves are stored
    reg [3:0]  lms_word;             // 0..7: channel, history/weights, pair
    reg [1:0]  slice_word;
    reg [63:0] slice [0:1];
    reg [3:0]  sfq [0:1];
    reg [4:0]  index;                // sample in the slice, 0..19
    reg        channel;
    reg [1:0]  oldest [0:1];         // where history[0] is, per channel

    assign in_ready = state == S_MAGIC || state == S_COUNT || state == S_FRAME0 ||
                      state == S_FRAME1 || state == S_LMS || state == S_SLICE;
    wire take = in_valid && in_ready;
    assign done = state == S_END && !out_valid;

    // ---- the filter's memory: {channel, n} ----
    reg [15:0] hmem [0:7];
    reg [17:0] wmem [0:7];

    // ---- the residual of the sample being decoded ----
    // round(round((q+1)^2.75) * {0.75, 2.5, 4.5, 7}), ties away from zero
    reg [14:0] magnitude;
    wire [2:0] qr = slice[channel][63:61];
    always @(*) case ({sfq[channel], qr[2:1]})
        6'd0:  magnitude = 15'd1;     6'd1:  magnitude = 15'd3;     6'd2:  magnitude = 15'd5;     6'd3:  magnitude = 15'd7;
        6'd4:  magnitude = 15'd5;     6'd5:  magnitude = 15'd18;    6'd6:  magnitude = 15'd32;    6'd7:  magnitude = 15'd49;
        6'd8:  magnitude = 15'd16;    6'd9:  magnitude = 15'd53;    6'd10: magnitude = 15'd95;    6'd11: magnitude = 15'd147;
        6'd12: magnitude = 15'd34;    6'd13: magnitude = 15'd113;   6'd14: magnitude = 15'd203;   6'd15: magnitude = 15'd315;
        6'd16: magnitude = 15'd63;    6'd17: magnitude = 15'd210;   6'd18: magnitude = 15'd378;   6'd19: magnitude = 15'd588;
        6'd20: magnitude = 15'd104;   6'd21: magnitude = 15'd345;   6'd22: magnitude = 15'd621;   6'd23: magnitude = 15'd966;
        6'd24: magnitude = 15'd158;   6'd25: magnitude = 15'd528;   6'd26: magnitude = 15'd950;   6'd27: magnitude = 15'd1477;
        6'd28: magnitude = 15'd228;   6'd29: magnitude = 15'd760;   6'd30: magnitude = 15'd1368;  6'd31: magnitude = 15'd2128;
        6'd32: magnitude = 15'd316;   6'd33: magnitude = 15'd1053;  6'd34: magnitude = 15'd1895;  6'd35: magnitude = 15'd2947;
        6'd36: magnitude = 15'd422;   6'd37: magnitude = 15'd1405;  6'd38: magnitude = 15'd2529;  6'd39: magnitude = 15'd3934;
        6'd40: magnitude = 15'd548;   6'd41: magnitude = 15'd1828;  6'd42: magnitude = 15'd3290;  6'd43: magnitude = 15'd5117;
        6'd44: magnitude = 15'd696;   6'd45: magnitude = 15'd2320;  6'd46: magnitude = 15'd4176;  6'd47: magnitude = 15'd6496;
        6'd48: magnitude = 15'd868;   6'd49: magnitude = 15'd2893;  6'd50: magnitude = 15'd5207;  6'd51: magnitude = 15'd8099;
        6'd52: magnitude = 15'd1064;  6'd53: magnitude = 15'd3548;  6'd54: magnitude = 15'd6386;  6'd55: magnitude = 15'd9933;
        6'd56: magnitude = 15'd1286;  6'd57: magnitude = 15'd4288;  6'd58: magnitude = 15'd7718;  6'd59: magnitude = 15'd12005;
        6'd60: magnitude = 15'd1536;  6'd61: magnitude = 15'd5120;  6'd62: magnitude = 15'd9216;  default: magnitude = 15'd14336;
    endcase
    reg signed [15:0] residual;
    wire signed [15:0] delta = residual >>> 4;

    // ---- one pass over the four taps ----
    // step 0..3 reads tap n, writes its new weight and starts its product;
    // the product is ready two clocks later and added on the third.
    reg [2:0] step;
    wire [1:0] n = step[1:0];
    wire [2:0] haddr = {channel, oldest[channel] + n};
    wire [15:0] hread = hmem[haddr];
    wire [17:0] wread = wmem[{channel, n}];
    wire signed [18:0] wsum = hread[15] ? $signed({wread[17], wread}) - delta
                                        : $signed({wread[17], wread}) + delta;
    wire [17:0] wnew = wsum[18] == wsum[17] ? wsum[17:0]
                       : wsum[18] ? 18'h20000 : 18'h1ffff;

    reg signed [15:0] hr;
    reg signed [17:0] wr;
    // "syn_preserve" keeps the product's register, and so the sum, out of one
    // multiply-and-accumulate block: Gowin 1.9.11.03 built that block so that
    // it did not do what is written here (board, 1 Dec 2026: noise).  Checked by
    // sim/netlist.sh, which runs what Gowin built beside this file.
    reg signed [33:0] product /* synthesis syn_preserve=1 */;
    reg signed [35:0] sum;
    reg stage_read, stage_product;
    always @(posedge clk) begin
        hr <= hread;
        wr <= wread;
        product <= hr * wr;
        stage_read <= state == S_MAC && !step[2];
        stage_product <= stage_read;
        if (state == S_SAMPLE) sum <= 36'sd0;
        else if (stage_product) sum <= sum + product;
    end

    wire signed [35:0] predicted = sum >>> 13;
    wire signed [35:0] unclamped = predicted + residual;
    wire [15:0] result = unclamped >  36'sd32767 ? 16'h7fff :
                         unclamped < -36'sd32768 ? 16'h8000 : unclamped[15:0];

    // ---- memory writes: the header's state, then the filter's own ----
    // an LMS word holds two values: the first is stored as the word arrives,
    // the second in the clock after
    wire lms_first = state == S_LMS && take;
    wire lms_second = state == S_LMS2;
    wire [2:0] lms_addr = {lms_word[2], lms_word[0], lms_second};
    wire [15:0] lms_value = lms_second ? gather[15:0] : in_data[31:16];
    always @(posedge clk) begin
        if ((lms_first || lms_second) && !lms_word[1])
            hmem[lms_addr] <= lms_value;
        else if (state == S_FINISH)
            hmem[{channel, oldest[channel]}] <= result;
        if ((lms_first || lms_second) && lms_word[1])
            wmem[lms_addr] <= {{2{lms_value[15]}}, lms_value};
        else if (state == S_MAC && !step[2])
            wmem[{channel, n}] <= wnew;
    end

    reg [15:0] held_left;
    wire [12:0] in_frame = in_data[28:16];      // S_FRAME1: fsamples

    always @(posedge clk) begin
        if (reset) begin
            state <= S_MAGIC;
            out_valid <= 1'b0;
            error <= 3'd0;
            left <= 16'd0; right <= 16'd0;
            remaining <= 32'd0;
            frame_left <= 13'd0;
        end else begin
            if (out_take) out_valid <= 1'b0;
            case (state)
                S_MAGIC: if (take) begin
                    if (in_data == 32'h716f6166) state <= S_COUNT;
                    else begin error <= 3'd1; state <= S_ERROR; end
                end
                S_COUNT: if (take) begin
                    remaining <= in_data;
                    if (in_data != 32'd0) state <= S_FRAME0;
                    else begin error <= 3'd1; state <= S_ERROR; end
                end
                S_FRAME0: if (take) begin
                    if (in_data == {8'd2, 24'd48000}) state <= S_FRAME1;
                    else begin error <= 3'd2; state <= S_ERROR; end
                end
                S_FRAME1: if (take) begin
                    // every frame but the last is full
                    if (in_data[31:16] != 16'd0 && in_data[31:16] <= 16'd5120 &&
                        (in_data[31:16] == 16'd5120 ? remaining >= 32'd5120
                                                    : remaining == {16'd0, in_data[31:16]})) begin
                        frame_left <= in_frame;
                        frame_bytes <= in_data[15:0] - 16'd40;
                        lms_word <= 4'd0;
                        state <= S_LMS;
                    end else begin error <= 3'd2; state <= S_ERROR; end
                end
                // words: left history, history, weights, weights; then right
                S_LMS: if (take) begin
                    gather <= in_data;
                    state <= S_LMS2;
                end
                S_LMS2: begin
                    lms_word <= lms_word + 4'd1;
                    if (lms_word == 4'd7) begin
                        oldest[0] <= 2'd0;
                        oldest[1] <= 2'd0;
                        slice_word <= 2'd0;
                        state <= S_SLICE;
                    end else
                        state <= S_LMS;
                end
                S_SLICE: if (take) begin
                    // kept with the first residual at the top: the scale
                    // factor's four bits go aside
                    if (!slice_word[0]) begin
                        sfq[slice_word[1]] <= in_data[31:28];
                        slice[slice_word[1]][63:36] <= in_data[27:0];
                    end else
                        slice[slice_word[1]][35:0] <= {in_data, 4'd0};
                    slice_word <= slice_word + 2'd1;
                    if (slice_word == 2'd3) begin
                        if (frame_bytes < 16'd16) begin error <= 3'd3; state <= S_ERROR; end
                        else begin
                            frame_bytes <= frame_bytes - 16'd16;
                            index <= 5'd0;
                            channel <= 1'b0;
                            state <= S_SAMPLE;
                        end
                    end
                end
                S_SAMPLE: begin
                    residual <= qr[0] ? -$signed({1'b0, magnitude}) : $signed({1'b0, magnitude});
                    step <= 3'd0;
                    state <= S_MAC;
                end
                S_MAC: begin
                    if (!step[2]) step <= step + 3'd1;
                    else if (!stage_read && !stage_product) state <= S_FINISH;
                end
                S_FINISH: begin
                    oldest[channel] <= oldest[channel] + 2'd1;
                    slice[channel] <= {slice[channel][60:0], 3'd0};
                    if (!channel) begin
                        held_left <= result;
                        channel <= 1'b1;
                        state <= S_SAMPLE;
                    end else begin
                        gather[15:0] <= result;
                        state <= S_OUT;
                    end
                end
                S_OUT: if (!out_valid || out_take) begin
                    left <= held_left;
                    right <= gather[15:0];
                    out_valid <= 1'b1;
                    remaining <= remaining - 32'd1;
                    frame_left <= frame_left - 13'd1;
                    channel <= 1'b0;
                    index <= index + 5'd1;
                    if (frame_left == 13'd1) begin
                        if (frame_bytes != 16'd0) begin error <= 3'd3; state <= S_ERROR; end
                        else state <= remaining == 32'd1 ? S_END : S_FRAME0;
                    end else if (index == 5'd19) begin
                        slice_word <= 2'd0;
                        state <= S_SLICE;
                    end else
                        state <= S_SAMPLE;
                end
                default: ;              // S_END, S_ERROR: until reset
            endcase
        end
    end
endmodule
