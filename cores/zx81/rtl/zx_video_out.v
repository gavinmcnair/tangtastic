// SPDX-License-Identifier: GPL-2.0-or-later
// The pixel side: places the stored ZX81 picture in a 1280x720 frame, asks
// zx_framebuffer.v for each line one line ahead, and draws the Companion's
// overlay on top.
//
// cx, cy and the frame size come from the HDMI transmitter; the colour put on
// `rgb` while cx = k is the pixel at k - 1.
//
//   screen 0  3x: 984 x 720, 240 lines of the picture, centred
//   screen 1  2x: 656 x 576, 288 lines, centred
//   screen 2  2x for a screen that shows only the top left 1024 x 600
module zx_video_out #(
    // picture line shown at the top of the window (see sim/README: measured)
    parameter signed [10:0] TOP3_PAL  = 11'sd28,
    parameter signed [10:0] TOP3_NTSC = 11'sd4,
    parameter signed [10:0] TOP2_PAL  = 11'sd4,
    parameter signed [10:0] TOP2_NTSC = -11'sd20
) (
    input  wire        pclk,
    input  wire [10:0] cx,
    input  wire [9:0]  cy,
    input  wire [10:0] frame_width,
    input  wire [9:0]  frame_height,
    input  wire [1:0]  screen,          // quasi static, any clock
    input  wire        ntsc,

    // line request to zx_framebuffer.v
    output reg         req_toggle,
    output reg  [8:0]  req_line,
    output reg         req_new_frame,
    // line buffer write, on clk
    input  wire        clk,
    input  wire        line_we,
    input  wire [6:0]  line_waddr,
    input  wire [31:0] line_wdata,

    // overlay bytes, on clk
    input  wire        reset,
    input  wire        osd_strobe,
    input  wire        mcu_start,
    input  wire [7:0]  mcu_data,
    output wire        osd_enabled,

    output wire [23:0] rgb
);
    reg [1:0] screen_s0, screen_s;
    reg       ntsc_s0, ntsc_s;
    always @(posedge pclk) begin
        screen_s0 <= screen;  screen_s <= screen_s0;
        ntsc_s0 <= ntsc;      ntsc_s <= ntsc_s0;
    end

    wire       triple = screen_s == 2'd0;
    wire       compact = screen_s == 2'd2;
    wire [1:0] scale_m1 = triple ? 2'd2 : 2'd1;
    wire [10:0] x0 = triple ? 11'd148 : compact ? 11'd184 : 11'd312;
    wire [9:0]  y0 = triple ? 10'd0 : compact ? 10'd12 : 10'd72;
    wire [9:0]  rows = triple ? 10'd720 : 10'd576;
    wire signed [10:0] top = triple ? (ntsc_s ? TOP3_NTSC : TOP3_PAL)
                                    : (ntsc_s ? TOP2_NTSC : TOP2_PAL);

    // ------------------------------------------------------------ lines
    // At the start of each screen line the picture line of the following one is
    // worked out; if it is a new one it is fetched during this line.
    wire        line_start = cx == 11'd0;
    wire [9:0]  next_cy = (cy >= frame_height - 10'd1) ? 10'd0 : cy + 10'd1;
    reg         n_in;               // the following line is in the window
    reg [1:0]   n_sub;
    reg signed [10:0] n_line;
    reg         c_in;               // this line
    reg signed [10:0] c_line;

    wire first_row = next_cy == y0;
    wire past_end = next_cy == y0 + rows || next_cy == 10'd0;

    function black_line(input signed [10:0] l);
        black_line = l < 0 || l > 11'sd319;
    endfunction

    reg stepped;
    always @(posedge pclk) begin
        stepped <= line_start;
        if (line_start) begin
            c_in <= n_in;
            c_line <= n_line;
            if (first_row) begin
                n_in <= 1'b1;
                n_sub <= 2'd0;
                n_line <= top;
            end else if (past_end) begin
                n_in <= 1'b0;
            end else if (n_in) begin
                if (n_sub == scale_m1) begin
                    n_sub <= 2'd0;
                    n_line <= n_line + 11'sd1;
                end else
                    n_sub <= n_sub + 2'd1;
            end
        end
        if (stepped && n_in && n_sub == 2'd0) begin
            req_toggle <= !req_toggle;
            // lines above the picture ask for one that gives black
            req_line <= black_line(n_line) ? {8'hFF, n_line[0]} : n_line[8:0];
            req_new_frame <= n_line == top;
        end
    end

    // ------------------------------------------------------------ pixels
    // px, sub and inw describe the position cx + 1
    reg [8:0] px;
    reg [1:0] hsub;
    reg       inw;
    always @(posedge pclk) begin
        if (cx + 11'd2 == x0) begin
            inw <= 1'b1;
            px <= 9'd0;
            hsub <= 2'd0;
        end else if (inw) begin
            if (hsub == scale_m1) begin
                hsub <= 2'd0;
                if (px == 9'd327) inw <= 1'b0;
                else px <= px + 9'd1;
            end else
                hsub <= hsub + 2'd1;
        end
    end

    reg [31:0] lbuf [0:127];
    reg [31:0] lq;
    always @(posedge clk) if (line_we) lbuf[line_waddr] <= line_wdata;
    always @(posedge pclk) lq <= lbuf[{c_line[0], px[8:3]}];

    reg       show_d;
    reg [2:0] nib_d;
    always @(posedge pclk) begin
        show_d <= inw && c_in && !black_line(c_line) && cy < y0 + rows && cy >= y0;
        nib_d <= px[2:0];
    end

    wire [3:0] irgb = show_d ? lq[{nib_d, 2'b00} +: 4] : 4'd0;
    function [7:0] level(input on, input bright);
        level = on ? (bright ? 8'hFF : 8'h88) : 8'h00;
    endfunction
    // the machine's colour is {bright, green, red, blue} (ZX81.sv: {i,g,r,b})
    wire [23:0] picture = {level(irgb[1], irgb[3]), level(irgb[2], irgb[3]),
                           level(irgb[0], irgb[3])};

    // ------------------------------------------------------------ overlay
    zx_osd osd (
        .clk(clk), .reset(reset),
        .data_in_strobe(osd_strobe), .data_in_start(mcu_start), .data_in(mcu_data),
        .enabled(osd_enabled),
        .pclk(pclk),
        .x(cx + 11'd1), .y(cy),
        .left(compact ? 11'd256 : 11'd384), .top(compact ? 10'd172 : 10'd232),
        .rgb_in(picture), .rgb_out(rgb)
    );
`ifdef SIMULATION
    initial begin
        req_toggle = 0; n_in = 0; c_in = 0; inw = 0; stepped = 0;
        n_line = 0; c_line = 0; px = 0; hsub = 0; n_sub = 0;
    end
`endif
endmodule
