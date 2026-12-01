// SPDX-License-Identifier: GPL-3.0-only
//
// Loads one cartridge or ROM file that the FPGA Companion has mounted as a
// drive, and delivers it as a byte stream with flow control. For a core with no
// menu processor of its own (see porting/COMPANION_PORTING.md, section 2).
//
// Connect to one slot of NanoMig's sd_card.v (rstart[n], image_mounted[n]).
// The file is read one 512 byte sector at a time into a block RAM and handed on
// from there, so the consumer may take as long as it likes per byte. Works with
// contiguous files (the card is read directly) and with fragmented ones (the
// Companion translates every sector).
//
// Written for this project; simulated by porting/sim/run.sh, NOT yet run on a
// board.
module companion_rom_loader #(
    parameter [31:0]  MAX_BYTES   = 32'd4194304,  // larger files are refused
    // clocks to wait after a mount before the first request, as 2^SETTLE_BITS.
    // The Companion sends "inserted" and then, separately, the start sector of a
    // contiguous file; asking in between would take the slow path needlessly.
    parameter integer SETTLE_BITS = 16,
    // clocks `loading` stays high after the last byte was taken, so that the
    // consumer's last memory write can finish in load mode (1..255)
    parameter [7:0]   TAIL_CLOCKS = 8'd16
) (
    input  wire        clk,            // the clock of sd_card.v
    input  wire        reset,          // configuration or PLL reset only, never
                                       // the console's reset

    // sd_card.v, one slot
    input  wire        mounted,        // image_mounted[slot]
    input  wire [63:0] image_size,     // sd_card's image_size
    output wire        sd_rstart,      // rstart[slot]
    output reg  [31:0] sd_rsector,     // rsector
    input  wire        sd_rbusy,
    input  wire        sd_rdone,
    input  wire        sd_outen,
    input  wire [8:0]  sd_outaddr,
    input  wire [7:0]  sd_outbyte,
    output wire        sd_active,      // owns the card interface (for a second user)

    // the core
    output reg         loading,        // a file is on its way; falls only when
                                       // the whole file has been delivered
    output reg         loaded,         // the last file arrived completely
    output reg         start,          // one clock: reset your write pointer
    output reg  [31:0] size,           // bytes of the file, valid from `start`
    output reg         rejected,       // the last file was larger than MAX_BYTES
    output wire [7:0]  data,
    output reg         valid,          // `data` is the next byte of the file
    input  wire        ready           // taken when valid and ready
);
    localparam [2:0] IDLE = 3'd0, SETTLE = 3'd1, REQUEST = 3'd2, TRANSFER = 3'd3,
                     FETCH = 3'd4, SEND = 3'd5, TAIL = 3'd6;

    reg [2:0]             state;
    reg                   dirty;   // an abandoned request may still complete: the
                                   // next completion must be thrown away
    reg [SETTLE_BITS-1:0] wait_cnt;
    reg [31:0]            left;    // bytes still to deliver
    reg [8:0]             index;   // position in the sector buffer
    reg [7:0]             tail_cnt;

    assign sd_rstart = state == REQUEST;
    assign sd_active = state == REQUEST || state == TRANSFER || dirty;

    // the sector buffer, one block RAM
    reg [7:0] sector_buf [0:511];
    reg [7:0] buf_q;
    wire      buf_we = sd_outen && (state == REQUEST || state == TRANSFER) && !dirty;
    always @(posedge clk) begin
        if (buf_we) sector_buf[sd_outaddr] <= sd_outbyte;
        buf_q <= sector_buf[index];
    end
    assign data = buf_q;

    wire size_zero = image_size == 64'd0;
    wire size_big  = image_size > {32'd0, MAX_BYTES};

    always @(posedge clk) begin
        if (reset) begin
            state <= IDLE;
            dirty <= 1'b0;
            loading <= 1'b0;
            loaded <= 1'b0;
            start <= 1'b0;
            rejected <= 1'b0;
            size <= 32'd0;
            left <= 32'd0;
            valid <= 1'b0;
            index <= 9'd0;
            sd_rsector <= 32'd0;
            wait_cnt <= {SETTLE_BITS{1'b0}};
            tail_cnt <= 8'd0;
        end else begin
            start <= 1'b0;

            if (mounted) begin
                // Whatever was going on is over. A request already made may
                // have been accepted by sd_card and will then still complete.
                if (state == REQUEST || state == TRANSFER) dirty <= 1'b1;
                valid <= 1'b0;
                index <= 9'd0;
                sd_rsector <= 32'd0;
                wait_cnt <= {SETTLE_BITS{1'b0}};
                if (!size_zero && !size_big) begin
                    state <= SETTLE;
                    size <= image_size[31:0];
                    left <= image_size[31:0];
                    loading <= 1'b1;
                    loaded <= 1'b0;
                    rejected <= 1'b0;
                    start <= 1'b1;
                end else begin
                    // Ejected (size 0) or too large. A finished game keeps
                    // running. A load that was cut short leaves `loading` high,
                    // so half a game is never started; the next file restarts.
                    state <= state == TAIL ? TAIL : IDLE;
                    if (size_big) rejected <= 1'b1;
                end
            end else case (state)
                SETTLE: begin
                    wait_cnt <= wait_cnt + 1'b1;
                    if (&wait_cnt) state <= REQUEST;
                end
                // Hold the request until the card starts on it. There is no
                // time limit: the Companion may be busy for a long time.
                // (sd_rdone here can only be the end of an abandoned transfer
                // that was already running: stay and keep asking)
                REQUEST:
                    if (sd_rdone) dirty <= 1'b0;
                    else if (sd_rbusy) state <= TRANSFER;
                TRANSFER:
                    if (sd_rdone) begin
                        if (dirty) begin
                            dirty <= 1'b0;
                            state <= REQUEST;          // now the one wanted
                        end else begin
                            index <= 9'd0;
                            state <= FETCH;
                        end
                    end
                FETCH: begin                           // block RAM read
                    valid <= 1'b1;
                    state <= SEND;
                end
                SEND:
                    if (ready) begin
                        valid <= 1'b0;
                        left <= left - 32'd1;
                        if (left == 32'd1) begin
                            tail_cnt <= 8'd1;
                            state <= TAIL;
                        end else if (index == 9'd511) begin
                            index <= 9'd0;
                            sd_rsector <= sd_rsector + 32'd1;
                            state <= REQUEST;
                        end else begin
                            index <= index + 9'd1;
                            state <= FETCH;
                        end
                    end
                TAIL: begin
                    tail_cnt <= tail_cnt + 8'd1;
                    if (tail_cnt >= TAIL_CLOCKS) begin
                        loading <= 1'b0;
                        loaded <= 1'b1;
                        state <= IDLE;
                    end
                end
                default: ;
            endcase
        end
    end
endmodule
