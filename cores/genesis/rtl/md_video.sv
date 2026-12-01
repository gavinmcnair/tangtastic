// The Mega Drive picture on a 1280x720 signal, with the menu overlay.
// SPDX-License-Identifier: GPL-3.0-or-later
//
// Derived from Gen Thang's framebuffer_sync.sv (itself from SNESTang / MDTang,
// nand2mario, GPL-3.0). The console's lines go through a ring of 32 lines and
// are scaled to a 4:3 window; the console is halted at its second line each
// frame until the screen is ready for it (frame_sync.sv, unchanged).
//
// Changes: the ring is two memories sized for 320 pixels (8 block RAMs instead
// of 12); the window can be placed for smaller screens which show only the top
// left of the picture; the MiSTle on screen display replaces the old text menu;
// a plain colour shows while no game runs; one output format only.
//
//   screen 0  1280x720 : 960x720 in the middle
//   screen 1  1024x768 : 960x720 at x 32
//   screen 2  1024x600 : 800x600 at x 112. The console is released about 57
//             screen lines before the window starts, because the window is
//             read faster than the console draws it.
module md_video (
    input  wire        clk,            // console clock
    input  wire        resetn,         // the console runs
    input  wire        clk_pixel,      // 74.25 MHz

    // console video, in clk
    input  wire        ce_pix,
    input  wire [3:0]  r,
    input  wire [3:0]  g,
    input  wire [3:0]  b,
    input  wire        interlace,      // quasi-static; no scanlines then
    input  wire [8:0]  x,
    input  wire [7:0]  y,
    input  wire [1:0]  resolution,     // [0] 320 wide, [1] 240 high
    output wire        pause_core,

    // settings and state, any clock, quasi-static
    input  wire [1:0]  screen,
    input  wire [1:0]  scanlines,
    input  wire        blend,
    input  wire        show_game,
    input  wire [1:0]  status,         // when not: 0 waiting, 1 loading, 2 refused

    // on screen display bytes (SPI target 2)
    input  wire        clk_osd,
    input  wire        reset_osd,
    input  wire        osd_strobe,
    input  wire        osd_start,
    input  wire [7:0]  osd_data,
    output reg         osd_enabled,

    // screen position from the HDMI encoder, and the pixel for it, clk_pixel
    input  wire [10:0] cx,
    input  wire [9:0]  cy,
    output reg  [23:0] rgb
);
    // ---- the ring of lines: x 0..255 in one memory, 256..319 in the other ----
    reg [11:0] mem_lo [0:8191];
    reg [11:0] mem_hi [0:2047];

    reg ce_pix_r;
    wire wr = ce_pix & ~ce_pix_r;
    wire [12:0] wa_lo = {y[4:0], x[7:0]};
    wire [10:0] wa_hi = {y[4:0], x[5:0]};
    always @(posedge clk) begin
        ce_pix_r <= ce_pix;
        if (wr && !x[8]) mem_lo[wa_lo] <= {r, g, b};
        // x runs one past the line (320) for a blank strobe, which must not come
        // round to pixel 256
        if (wr && x[8:6] == 3'b100) mem_hi[wa_hi] <= {r, g, b};
    end

    reg [8:0] xx;              // console pixel being shown
    reg [7:0] yy;
    reg [11:0] q_lo, q_hi;
    reg        q_sel;
    always @(posedge clk_pixel) begin
        q_lo <= mem_lo[{yy[4:0], xx[7:0]}];
        q_hi <= mem_hi[{yy[4:0], xx[5:0]}];
        q_sel <= xx[8];
    end
    wire [11:0] q = q_sel ? q_hi : q_lo;

    // ---- settings, taken at the top of a frame -------------------------------
    reg [1:0] scr_s1, scr;
    reg [1:0] sl_s1, sl;
    reg       bl_s1, bl, il_s1, il, go_s1, go;
    reg [1:0] st_s1, st;
    reg       wide;                     // the console's 320 pixel mode
    reg       tall;
    reg [1:0] res_s1;
    always @(posedge clk_pixel) begin
        scr_s1 <= screen; sl_s1 <= scanlines; bl_s1 <= blend;
        il_s1 <= interlace; go_s1 <= show_game; st_s1 <= status;
        res_s1 <= resolution;
        sl <= sl_s1; bl <= bl_s1; il <= il_s1; go <= go_s1; st <= st_s1;
        wide <= res_s1[0];
        tall <= res_s1[1];
        if (cx == 11'd0 && cy == 10'd0) scr <= scr_s1;
    end

    wire lowres = scr == 2'd2;
    wire [10:0] win_w = lowres ? 11'd800 : 11'd960;
    wire [9:0]  win_h = lowres ? 10'd600 : 10'd720;
    wire [10:0] x_begin = scr == 2'd2 ? 11'd111 : scr == 2'd1 ? 11'd31 : 11'd159;
    wire [10:0] x_end = x_begin + win_w;
    wire [10:0] src_w = wide ? 11'd320 : 11'd256;
    wire [9:0]  src_h = tall ? 10'd240 : 10'd224;

    // ---- frame lock ----------------------------------------------------------
    // high from one place in each screen frame, where the console may start
    reg hdmi_first_line;
    always @(posedge clk_pixel)
        hdmi_first_line <= cy == (scr == 2'd2 ? 10'd693 : 10'd0) && cx >= 11'd160;
    frame_sync sync (
        .clk(clk), .resetn(resetn), .x(x), .y(y), .hdmi_first_line(hdmi_first_line),
        .pause_core(pause_core)
    );

    // ---- scaling: fractional counters, as upstream ---------------------------
    reg        active;
    reg [10:0] xcnt;
    reg [10:0] ycnt;
    reg [9:0]  cy_r;
    wire [10:0] xcnt_next = xcnt + src_w;
    wire [10:0] ycnt_next = ycnt + {1'b0, src_h};
    wire        active_t = cx == x_begin || (active && cx != x_end);
    always @(posedge clk_pixel) begin
        if (cx == x_begin) active <= 1'b1;
        else if (cx == x_end) active <= 1'b0;

        if (cx == x_begin || active) begin
            xcnt <= xcnt_next;
            if (xcnt_next >= win_w) begin
                xcnt <= xcnt_next - win_w;
                xx <= xx + 9'd1;
            end
        end

        cy_r <= cy;
        if (cy[0] != cy_r[0]) begin
            ycnt <= ycnt_next;
            if (ycnt_next >= {1'b0, win_h}) begin
                ycnt <= ycnt_next - {1'b0, win_h};
                yy <= yy + 8'd1;
            end
        end

        if (cx == 11'd0) begin
            xx <= 9'd0;
            xcnt <= 11'd0;
        end
        if (cy == 10'd0) begin
            yy <= 8'd0;
            ycnt <= 11'd0;
        end
    end

    // ---- on screen display: 128x64 bits, four times, in the window's middle --
    (* syn_ramstyle = "block_ram" *) reg [7:0] osd_mem [0:1023];
    reg [1:0] osd_cmd;                  // 1 show/hide, 2 data
    reg       osd_first;
    reg [9:0] osd_waddr;
    wire      osd_we = osd_strobe && !osd_start && osd_cmd == 2'd2 && !osd_first;
    always @(posedge clk_osd) begin
        if (reset_osd) begin
            osd_enabled <= 1'b0;
            osd_cmd <= 2'd0;
            osd_first <= 1'b0;
            osd_waddr <= 10'd0;
        end else if (osd_strobe) begin
            if (osd_start) begin
                osd_cmd <= osd_data[7:2] == 6'd0 ? osd_data[1:0] : 2'd0;
                osd_first <= 1'b1;
            end else begin
                osd_first <= 1'b0;
                if (osd_cmd == 2'd1 && osd_first) osd_enabled <= osd_data[0];
                if (osd_cmd == 2'd2) begin
                    if (osd_first) osd_waddr <= {osd_data[6:0], 3'b000};
                    else           osd_waddr <= osd_waddr + 10'd1;
                end
            end
        end
    end
    always @(posedge clk_osd)
        if (osd_we) osd_mem[osd_waddr] <= osd_data;

    wire [10:0] osd_x = cx - (scr == 2'd0 ? 11'd384 : 11'd256);
    wire [9:0]  osd_y = cy - (lowres ? 10'd172 : 10'd232);
    reg         osd_on1, osd_on2, osd_in;
    reg  [7:0]  osd_q;
    reg  [2:0]  osd_bit;
    always @(posedge clk_pixel) begin
        osd_on1 <= osd_enabled;
        osd_on2 <= osd_on1;
        osd_q <= osd_mem[{osd_y[7:5], osd_x[8:2]}];
        osd_bit <= osd_y[4:2];
        osd_in <= osd_on2 && osd_x[10:9] == 2'd0 && osd_y[9:8] == 2'd0;
    end
    wire osd_pixel = osd_q[osd_bit];

    // ---- colour --------------------------------------------------------------
    // blend averages each console pixel with the one to its left; scanlines dim
    // the lower half of each console line
    reg        scan;
    reg [8:0]  xx_r, xx_px;
    reg [11:0] q_r, prev_px;
    wire [11:0] left_px = xx_r != xx_px ? q_r : prev_px;
    wire       in_window = active && cy < win_h;
    always @(posedge clk_pixel) begin
        scan <= ycnt >= {2'b0, win_h[9:1]} && !il;
        xx_r <= xx;
        xx_px <= xx_r;
        q_r <= q;
        prev_px <= active ? left_px : q;
    end

    function automatic [7:0] chan(input [3:0] a, input [3:0] l,
                                  input blend_on, input [1:0] dim);
        reg [4:0] s;
        reg [7:0] v;
        begin
            // s is twice the value; a plain pixel i comes out as {i, i}
            s = blend_on ? {1'b0, a} + {1'b0, l} : {a, 1'b0};
            v = {s[4:1], s[4:1] | {s[0], 3'b000}};
            case (dim)
                2'd1:    chan = v - {2'b00, v[7:2]};
                2'd2:    chan = {1'b0, v[7:1]};
                default: chan = v;
            endcase
        end
    endfunction

    wire [1:0] dim = scan ? sl : 2'd0;
    wire [23:0] game = {chan(q[11:8], left_px[11:8], bl, dim),
                        chan(q[7:4], left_px[7:4], bl, dim),
                        chan(q[3:0], left_px[3:0], bl, dim)};
    wire [23:0] plain = st == 2'd2 ? 24'h600000 : st == 2'd1 ? 24'h004000 : 24'h000050;

    always @(posedge clk_pixel)
        if (osd_in)
            rgb <= osd_pixel ? 24'hffffff : 24'h181848;
        else if (in_window)
            rgb <= go ? game : plain;
        else
            rgb <= 24'h000000;
endmodule
