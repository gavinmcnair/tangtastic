// SPDX-License-Identifier: GPL-2.0-or-later
// The ZX81 picture on its way to the screen. The machine's frames have a
// length of their own (the program decides it), HDMI has a fixed one, so each
// frame is stored in SDRAM and shown from there. Three buffers: one being
// written, one being shown, one spare, so a picture is never torn.
//
// A line is 328 pixels of 4 bits {i,g,r,b}: 41 words, pixel 0 in bits 3:0.
// Word address {buffer, line, word} = 2 + 9 + 6 bits.
//
// The reader fetches one line into a two line buffer when the pixel side asks
// for it, with a toggle; the asking side is in the other clock domain and
// leaves its line number and flag unchanged until the next request.
module zx_framebuffer (
    input  wire        clk,             // machine and SDRAM clock
    input  wire        reset,

    // from the machine
    input  wire        ce_pix,
    input  wire [3:0]  irgb,
    input  wire        hblank,
    input  wire        vblank,

    // from the pixel side (other clock)
    input  wire        req_toggle,
    input  wire [8:0]  req_line,
    input  wire        req_new_frame,

    // line buffer write
    output reg         line_we,
    output reg  [6:0]  line_waddr,      // {line parity, word}
    output reg  [31:0] line_wdata,

    // sdram32.v
    output wire        mem_req,
    output wire        mem_we,
    output wire [18:0] mem_addr,
    output wire [31:0] mem_wdata,
    input  wire        mem_ack,
    input  wire [31:0] mem_rdata,
    input  wire        mem_rvalid,
    input  wire        mem_ready,

    output reg         frame_done,      // one clock: a picture has been stored
    output reg  [9:0]  frame_lines,     // its number of lines
    output reg         overrun          // sticky: a word was lost
);
    localparam [8:0] WIDTH = 9'd328;
    localparam [9:0] MAX_LINES = 10'd320;
    localparam [9:0] MIN_LINES = 10'd100;

    reg [2:0] toggle_sync;
    always @(posedge clk) toggle_sync <= {toggle_sync[1:0], req_toggle};
    wire request = toggle_sync[2] != toggle_sync[1];
    reg  have_frame;
    // the pixel side starts a new picture: show the newest one
    wire take_new = request && req_new_frame && have_frame;
    reg  last_we;                 // what was on offer when the memory looked

    // ------------------------------------------------------------ writer
    reg [8:0]  x;
    reg [9:0]  y;
    reg        hb_old, vb_old;
    reg [27:0] shift;
    reg        wr_pending;
    reg [16:0] wr_addr;
    reg [31:0] wr_data;

    reg [1:0]  wbuf, last_buf, disp_buf;
    reg [9:0]  height [0:2];

    function [1:0] spare(input [1:0] a, input [1:0] b);
        spare = (a != 2'd0 && b != 2'd0) ? 2'd0 :
                (a != 2'd1 && b != 2'd1) ? 2'd1 : 2'd2;
    endfunction

    wire visible = !hblank && !vblank && x < WIDTH && y < MAX_LINES;

    always @(posedge clk) begin
        if (reset) begin
            x <= 9'd0;
            y <= 10'd0;
            hb_old <= 1'b1;
            vb_old <= 1'b1;
            wr_pending <= 1'b0;
            wbuf <= 2'd1;
            last_buf <= 2'd0;
            have_frame <= 1'b0;
            frame_done <= 1'b0;
            frame_lines <= 10'd0;
            overrun <= 1'b0;
            shift <= 28'd0;
            wr_addr <= 17'd0;
            wr_data <= 32'd0;
        end else begin
            frame_done <= 1'b0;
            if (mem_ack && last_we) wr_pending <= 1'b0;

            if (ce_pix) begin
                hb_old <= hblank;
                vb_old <= vblank;

                if (hblank) x <= 9'd0;
                else if (!(&x)) x <= x + 9'd1;

                if (visible) begin
                    shift <= {irgb, shift[27:4]};
                    if (x[2:0] == 3'd7) begin
                        if (wr_pending && !(mem_ack && last_we)) overrun <= 1'b1;
                        wr_pending <= mem_ready;
                        wr_addr <= {wbuf, y[8:0], x[8:3]};
                        wr_data <= {irgb, shift};
                    end
                end

                // a line ends
                if (hblank && !hb_old && !vblank && !(&y)) y <= y + 10'd1;

                // a picture ends
                if (vblank && !vb_old) begin
                    if (y >= MIN_LINES) begin
                        height[wbuf] <= y > MAX_LINES ? MAX_LINES : y;
                        frame_lines <= y > MAX_LINES ? MAX_LINES : y;
                        frame_done <= 1'b1;
                        last_buf <= wbuf;
                        have_frame <= 1'b1;
                        wbuf <= spare(wbuf, take_new ? last_buf : disp_buf);
                    end
                end
                if (vblank) y <= 10'd0;
            end
        end
    end

    // ------------------------------------------------------------ reader
    localparam [1:0] R_IDLE = 2'd0, R_ASK = 2'd1, R_WAIT = 2'd2, R_BLANK = 2'd3;
    reg [1:0] rstate;
    reg [8:0] rline;
    reg [5:0] rword;
    reg       disp_valid;

    always @(posedge clk) begin
        if (reset) begin
            rstate <= R_IDLE;
            disp_buf <= 2'd0;
            disp_valid <= 1'b0;
            line_we <= 1'b0;
            line_waddr <= 7'd0;
            line_wdata <= 32'd0;
            rline <= 9'd0;
            rword <= 6'd0;
        end else begin
            line_we <= 1'b0;
            if (take_new) begin
                disp_buf <= last_buf;
                disp_valid <= 1'b1;
            end

            if (request) begin
                rline <= req_line;
                rword <= 6'd0;
                // decided one clock later, when disp_buf is settled
                rstate <= R_BLANK;
            end else case (rstate)
                R_BLANK:
                    if (rword == 6'd0 && disp_valid &&
                        {1'b0, rline} < height[disp_buf])
                        rstate <= R_ASK;
                    else begin                    // nothing there: black
                        line_we <= 1'b1;
                        line_waddr <= {rline[0], rword};
                        line_wdata <= 32'd0;
                        rword <= rword + 6'd1;
                        if (rword == 6'd40) rstate <= R_IDLE;
                    end
                R_ASK:
                    if (mem_ack && !last_we) rstate <= R_WAIT;
                R_WAIT:
                    if (mem_rvalid) begin
                        line_we <= 1'b1;
                        line_waddr <= {rline[0], rword};
                        line_wdata <= mem_rdata;
                        rword <= rword + 6'd1;
                        rstate <= rword == 6'd40 ? R_IDLE : R_ASK;
                    end
                default: ;
            endcase
        end
    end

    // ------------------------------------------------------------ one port
    // writes first: they cannot wait long, a line fetch can
    always @(posedge clk) last_we <= mem_we;

    assign mem_we = wr_pending;
    assign mem_req = (wr_pending && !(mem_ack && last_we)) ||
                     (rstate == R_ASK && !wr_pending && !(mem_ack && !last_we));
    assign mem_addr = {2'b00, wr_pending ? wr_addr : {disp_buf, rline, rword}};
    assign mem_wdata = wr_data;
endmodule
