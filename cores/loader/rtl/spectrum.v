// How loud the music is in eight bands of pitch, about an octave apart, for the
// visualisations: "levels" holds 0..15 for each, band 0 (the lowest) in bits
// 3:0, changed once a picture.
//
// Seven cutoffs, each two one-pole low passes in a row (y += (x - y) >> n,
// n 1..7: about 3.5 kHz down to 40 Hz at 48 kHz); a band is what one cutoff
// passes and the next does not.  Each band has an envelope that rises at once
// and falls by a 512th a sample; a bar is that in steps of about 1.5 dB, less
// an offset set from the menu's tracks so that loud passages fill it.  It goes
// up at once and down a step a picture.
//
// One thing at a time, in some sixty clocks of the 1546 between samples.
// sim/spectrum_model.h is the same sums in C.
module spectrum (
    input  wire        clk,
    input  wire        clk_audio,     // rises once a sample, after left and right
    input  wire [15:0] left,
    input  wire [15:0] right,
    input  wire        frame,         // one clock, once a picture
    output reg  [31:0] levels
);
    localparam IDLE = 4'd0, LOW1 = 4'd1, LOW2 = 4'd2, LOW3 = 4'd3, LOW4 = 4'd4,
               BAND = 4'd5, SIZE = 4'd6, ENV = 4'd7, LAST = 4'd8,
               LOAD = 4'd9, NORM = 4'd10, SHOW = 4'd11;

    reg signed [24:0] low [0:7];      // a cutoff's two low passes, in 256ths
    reg signed [24:0] lower [0:7];
    reg        [24:0] envelope [0:7];
    integer i;
    initial begin
        for (i = 0; i < 8; i = i + 1) begin
            low[i] = 25'd0; lower[i] = 25'd0; envelope[i] = 25'd0;
        end
        levels = 32'd0;
    end

    reg        was = 1'b0, sample_due = 1'b0, frame_due = 1'b0;
    reg [3:0]  st = IDLE;
    reg [2:0]  k = 3'd0;              // the cutoff, or in a picture's work, band
    reg signed [24:0] x = 25'd0, d = 25'd0, passed = 25'd0, above = 25'd0, band = 25'd0;
    reg [23:0] size = 24'd0;
    reg [15:0] norm = 16'd0;
    reg [3:0]  top = 4'd0;

    wire signed [16:0] sum = $signed({left[15], left}) >>> 1;
    wire signed [16:0] other = $signed({right[15], right}) >>> 1;
    wire signed [16:0] mono = sum + other;

    wire [2:0] shift = k;             // the cutoff's n, less one
    wire signed [24:0] step = (d >>> shift) >>> 1;
    wire signed [24:0] low_new = low[k] + step;
    wire signed [24:0] lower_new = lower[k] + step;
    wire signed [24:0] magnitude = band[24] ? -band : band;
    // envelope 7 - k takes cutoff k's band, envelope 0 what is below the last
    wire [2:0] e = st == ENV ? ~k : st == LAST ? 3'd0 : k;
    wire [24:0] held = envelope[e];
    wire [24:0] fallen = held - (held >> 9);

    // a bar's new length from its band's envelope, normalised
    wire [5:0] steps = top > 4'd1 ? {top, norm[14:13]} : 6'd0;
    reg [5:0] offset;
    always @(*)
        case (k)
            3'd0: offset = 6'd29;          // the bass a little up: it is
            3'd1: offset = 6'd31;          // the middle column
            3'd2, 3'd3: offset = 6'd33;
            3'd7: offset = 6'd35;
            default: offset = 6'd34;
        endcase
    wire [5:0] over = steps > offset ? steps - offset : 6'd0;
    wire [3:0] now = over > 6'd15 ? 4'd15 : over[3:0];
    wire [3:0] shown = levels[{k, 2'b00} +: 4];

    always @(posedge clk) begin
        was <= clk_audio;
        if (frame)
            frame_due <= 1'b1;
        case (st)
            IDLE:
                if (frame_due) begin
                    frame_due <= 1'b0;
                    k <= 3'd0;
                    st <= LOAD;
                end else if (sample_due) begin
                    sample_due <= 1'b0;
                    x <= {mono, 8'd0};
                    above <= {mono, 8'd0};
                    k <= 3'd0;
                    st <= LOW1;
                end
            LOW1: begin d <= x - low[k]; st <= LOW2; end
            LOW2: begin low[k] <= low_new; passed <= low_new; st <= LOW3; end
            LOW3: begin d <= passed - lower[k]; st <= LOW4; end
            LOW4: begin lower[k] <= lower_new; passed <= lower_new; st <= BAND; end
            BAND: begin band <= above - passed; above <= passed; st <= SIZE; end
            SIZE: begin size <= magnitude[23:0]; st <= ENV; end
            ENV: begin
                envelope[e] <= {1'b0, size} > held ? {1'b0, size} : fallen;
                if (k == 3'd6) begin
                    band <= above;
                    st <= LAST;
                end else begin
                    k <= k + 3'd1;
                    st <= LOW1;
                end
            end
            LAST: begin                         // two clocks: its size, then it
                if (k == 3'd6) begin
                    size <= magnitude[23:0];
                    k <= 3'd7;
                end else begin
                    envelope[e] <= {1'b0, size} > held ? {1'b0, size} : fallen;
                    st <= IDLE;
                end
            end
            LOAD: begin norm <= held[23:8]; top <= 4'd15; st <= NORM; end
            NORM:
                if (norm[15] || top == 4'd0)
                    st <= SHOW;
                else begin
                    norm <= {norm[14:0], 1'b0};
                    top <= top - 4'd1;
                end
            SHOW: begin
                levels[{k, 2'b00} +: 4] <= now >= shown ? now : shown - 4'd1;
                k <= k + 3'd1;
                st <= k == 3'd7 ? IDLE : LOAD;
            end
            default: st <= IDLE;
        endcase
        if (clk_audio && !was)
            sample_due <= 1'b1;
    end
endmodule
