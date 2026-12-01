// The 1280x720 screen for the Vectrex picture: reads the picture a line at a
// time out of the SDRAM (rtl/vfb_mem.sv) with no scaling (the beam is drawn at
// the size it is shown), makes a grey or green phosphor colour from the
// brightness byte, and lays the Companion's overlay over it. Structure (one
// line fetched ahead, the two clock line buffer, the one-pixel look ahead and
// the overlay) is that of arcade/rtl/fb_video.sv. Written for this project.
// SPDX-License-Identifier: GPL-3.0-only
//
//   lcd turned  picture      at (x0, y0)
//   0   0       540 x 720    (370, 0)
//   0   1       720 x 540    (280, 90)
//   1   0       450 x 600    (287, 0)    1024x600 screen: its top left
//   1   1       600 x 450    (212, 75)
module vfb_video #(
    parameter integer FRAME_W = 1650,
    parameter integer FRAME_H = 750
) (
    input  wire        clk_mem,
    input  wire        lb_we,
    input  wire [8:0]  lb_addr,
    input  wire [31:0] lb_data,

    input  wire        clk,
    input  wire        lcd,
    input  wire        turned,
    input  wire        green,
    input  wire [1:0]  status,           // 0 waiting, 1 loading, 2 bad file, 3 running
    input  wire        osd_strobe,
    input  wire        osd_start,
    input  wire [7:0]  osd_data,

    input  wire        clk_pixel,
    input  wire        pixel_reset,
    input  wire [10:0] cx,
    input  wire [9:0]  cy,
    output wire [23:0] rgb,

    output reg         rd_toggle,
    output reg  [9:0]  rd_line,
    output reg         rd_bank,
    output reg  [7:0]  rd_words
);
    reg [3:0] m1 = 4'd0, m2 = 4'd0;
    always @(posedge clk_pixel) begin
        m1 <= {lcd, turned, status};
        m2 <= m1;
    end
    reg       p_lcd = 1'b0, p_turn = 1'b0, p_green = 1'b0;
    reg [1:0] p_status = 2'd0;
    always @(posedge clk_pixel)
        if (cx == 11'd8 && cy == 10'd723) begin
            p_lcd <= m2[3]; p_turn <= m2[2]; p_status <= m2[1:0]; p_green <= green;
        end

    reg [10:0] x0, w;
    reg [9:0]  y0, h;
    always @* begin
        case ({p_lcd, p_turn})
            2'b00: begin x0 = 11'd370; y0 = 10'd0;  w = 11'd540; h = 10'd720; end
            2'b01: begin x0 = 11'd280; y0 = 10'd90; w = 11'd720; h = 10'd540; end
            2'b10: begin x0 = 11'd287; y0 = 10'd0;  w = 11'd450; h = 10'd600; end
            2'b11: begin x0 = 11'd212; y0 = 10'd75; w = 11'd600; h = 10'd450; end
        endcase
    end

    // one line ahead
    wire [9:0]  next_cy = cy == FRAME_H - 1 ? 10'd0 : cy + 10'd1;
    wire        in_lines = next_cy >= y0 && {1'b0, next_cy} < {1'b0, y0} + {1'b0, h};
    reg         next_vis, cur_vis, cur_bank, next_bank;
    always @(posedge clk_pixel) begin
        if (cx == 11'd0) begin
            cur_vis <= next_vis;
            cur_bank <= next_bank;
            next_vis <= in_lines;
            if (in_lines) begin
                next_bank <= next_cy[0];
                rd_toggle <= !rd_toggle;
                rd_line <= next_cy - y0;
                rd_bank <= next_cy[0];
                rd_words <= (w + 11'd3) >> 2;
            end
        end
        if (pixel_reset) begin
            rd_toggle <= 1'b0; next_vis <= 1'b0; cur_vis <= 1'b0; cur_bank <= 1'b0;
            next_bank <= 1'b0; rd_line <= 10'd0; rd_bank <= 1'b0; rd_words <= 8'd135;
        end
    end

    // the line buffer: two lines of 256 words, four pixels a word
    reg [31:0] lbuf [0:511];
    always @(posedge clk_mem) if (lb_we) lbuf[lb_addr] <= lb_data;

    reg [9:0]   col;
    reg         in_window;
    wire [11:0] next2 = {1'b0, cx} + 12'd2;
    reg [31:0]  quad;
    reg [1:0]   lane;
    reg         visible;
    always @(posedge clk_pixel) begin
        if (next2 == {1'b0, x0}) begin
            col <= 10'd0;
            in_window <= 1'b1;
        end else if (in_window) begin
            if (next2 == {1'b0, x0} + {1'b0, w}) in_window <= 1'b0;
            else col <= col + 10'd1;
        end
        quad <= lbuf[{cur_bank, col[9:2]}];
        lane <= col[1:0];
        visible <= in_window && cur_vis;
        if (pixel_reset) begin in_window <= 1'b0; visible <= 1'b0; end
    end
    wire [7:0] g = lane == 2'd0 ? quad[7:0] : lane == 2'd1 ? quad[15:8] :
                   lane == 2'd2 ? quad[23:16] : quad[31:24];
    wire [23:0] game_rgb =
        p_status == 2'd0 ? 24'h000055 :
        p_status == 2'd1 ? 24'h005500 :
        p_status == 2'd2 ? 24'h550000 :
        !visible ? 24'h000000 :
        p_green ? {8'd0, g, {2'b00, g[7:2]}} : {g, g, g};

    reg       o_toggle = 1'b0, o_start;
    reg [7:0] o_data;
    always @(posedge clk)
        if (osd_strobe) begin
            o_toggle <= !o_toggle;
            o_start <= osd_start;
            o_data <= osd_data;
        end
    reg [2:0] o_sync = 3'd0;
    always @(posedge clk_pixel) o_sync <= {o_sync[1:0], o_toggle};
    wire p_strobe = o_sync[2] ^ o_sync[1];

    wire [10:0] osd_hs = p_lcd ? FRAME_W / 2 + 512 : FRAME_W / 2 + 640;
    wire [9:0]  osd_vs = p_lcd ? FRAME_H / 2 + 300 : FRAME_H / 2 + 360;
    wire ohs = cx >= osd_hs && cx < osd_hs + 11'd40;
    wire ovs = !(cy >= osd_vs && cy < osd_vs + 10'd5);

    wire [5:0] r, gg, b;
    osd_u8g2 osd (
        .clk(clk_pixel), .reset(pixel_reset),
        .data_in_strobe(p_strobe), .data_in_start(o_start), .data_in(o_data),
        .hs(ohs), .vs(ovs),
        .r_in(game_rgb[23:18]), .g_in(game_rgb[15:10]), .b_in(game_rgb[7:2]),
        .r_out(r), .g_out(gg), .b_out(b), .osd_status()
    );
    assign rgb = {r, r[5:4], gg, gg[5:4], b, b[5:4]};
endmodule
