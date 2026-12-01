// The 1280x720 screen: reads the picture a line at a time out of the frame
// buffer (rtl/fb_sdram.sv), scales it into the chosen window, and lays the
// Companion's overlay over it. The overlay wiring follows sms/rtl/sms_video.sv
// of this project. Written for this project.
// SPDX-License-Identifier: GPL-3.0-only
//
// The picture in memory is 224 x 256 (turned upright) or 256 x 224 (as the
// beam drew it, for a screen standing on its side).
//
//   screen    size         upright           on its side
//   1280x720  sharp        448 x 512         768 x 672   (2x, 3x)
//   1280x720  full height  540 x 720         960 x 720   (3:4, 4:3)
//   1024x600  sharp        448 x 512         512 x 448   (2x, 2x)
//   1024x600  full height  450 x 600         800 x 600
//
// For 1024x600 the picture sits in the top left 1024x600 of the 720p frame,
// which is all that such a screen shows when it does not scale.
module fb_video #(
    parameter integer FRAME_W = 1650,
    parameter integer FRAME_H = 750
) (
    // memory clock side: the line buffer's write port
    input  wire        clk_mem,
    input  wire        lb_we,
    input  wire [7:0]  lb_addr,
    input  wire [31:0] lb_data,

    // game clock side
    input  wire        clk,
    input  wire        small_screen,     // 1024x600
    input  wire        full_height,
    input  wire        sideways,
    input  wire [1:0]  status,           // 0 waiting, 1 loading, 2 bad file, 3 running
    // overlay bytes from the Companion
    input  wire        osd_strobe,
    input  wire        osd_start,
    input  wire [7:0]  osd_data,

    // pixel clock side
    input  wire        clk_pixel,
    input  wire        pixel_reset,
    input  wire [10:0] cx,
    input  wire [9:0]  cy,
    output wire [23:0] rgb,              // one clock behind cx / cy

    // requests to the frame buffer (data stable between toggles)
    output reg         rd_toggle,
    output reg  [8:0]  rd_line,
    output reg         rd_bank,
    output reg  [7:0]  rd_words,
    output reg         screen_toggle
);
    // ---- slowly changing signals, to the pixel clock ----
    reg [4:0] m1 = 5'd0, m2 = 5'd0;
    always @(posedge clk_pixel) begin
        m1 <= {small_screen, full_height, sideways, status};
        m2 <= m1;
    end
    // taken over once a frame, in the blanking, so that a change of settings
    // never splits a picture
    reg       p_small = 1'b0, p_full = 1'b0, p_side = 1'b0;
    reg [1:0] p_status = 2'd0;
    always @(posedge clk_pixel)
        if (cx == 11'd8 && cy == 10'd723) begin
            p_small <= m2[4];
            p_full <= m2[3];
            p_side <= m2[2];
            p_status <= m2[1:0];
        end

    reg [10:0] x0, w;
    reg [9:0]  y0, h;
    always @* begin
        case ({p_small, p_full, p_side})
            3'b000: begin x0 = 11'd416; y0 = 10'd104; w = 11'd448; h = 10'd512; end
            3'b001: begin x0 = 11'd256; y0 = 10'd24;  w = 11'd768; h = 10'd672; end
            3'b010: begin x0 = 11'd370; y0 = 10'd0;   w = 11'd540; h = 10'd720; end
            3'b011: begin x0 = 11'd160; y0 = 10'd0;   w = 11'd960; h = 10'd720; end
            3'b100: begin x0 = 11'd288; y0 = 10'd44;  w = 11'd448; h = 10'd512; end
            3'b101: begin x0 = 11'd256; y0 = 10'd76;  w = 11'd512; h = 10'd448; end
            3'b110: begin x0 = 11'd287; y0 = 10'd0;   w = 11'd450; h = 10'd600; end
            3'b111: begin x0 = 11'd112; y0 = 10'd0;   w = 11'd800; h = 10'd600; end
        endcase
    end
    wire [10:0] src_w = p_side ? 11'd256 : 11'd224;
    wire [9:0]  src_h = p_side ? 10'd224 : 10'd256;

    // ---- one line ahead: which source line the next screen line shows ----
    wire [9:0]  next_cy = cy == FRAME_H - 1 ? 10'd0 : cy + 10'd1;
    wire        first = next_cy == y0;
    wire        in_lines = next_cy >= y0 && {1'b0, next_cy} < {1'b0, y0} + {1'b0, h};
    reg [8:0]   next_row;
    reg [10:0]  yacc;
    reg         next_vis, cur_vis, cur_bank;
    wire [10:0] ysum = yacc + {1'b0, src_h};
    wire        advance = ysum >= {1'b0, h};
    wire [8:0]  row_after = first ? 9'd0 : next_row + {8'd0, advance};

    always @(posedge clk_pixel) begin
        if (cx == 11'd0) begin
            cur_vis <= next_vis;
            cur_bank <= next_row[0];
            next_vis <= in_lines;
            if (in_lines) begin
                next_row <= row_after;
                yacc <= first ? 11'd0 : advance ? ysum - {1'b0, h} : ysum;
                if (first || advance) begin
                    rd_toggle <= !rd_toggle;
                    rd_line <= row_after;
                    rd_bank <= row_after[0];
                    rd_words <= src_w[8:1];
                end
            end
            if (cy == 10'd721) screen_toggle <= !screen_toggle;
        end
        if (pixel_reset) begin
            rd_toggle <= 1'b0; screen_toggle <= 1'b0; next_vis <= 1'b0;
            cur_vis <= 1'b0; cur_bank <= 1'b0; next_row <= 9'd0; yacc <= 11'd0;
            rd_line <= 9'd0; rd_bank <= 1'b0; rd_words <= 8'd112;
        end
    end

    // ---- the line buffer: two lines of 128 words, two pixels a word ----
    reg [31:0] lbuf [0:255];
    always @(posedge clk_mem) if (lb_we) lbuf[lb_addr] <= lb_data;

    // col / in_window describe the pixel after the one cx names
    reg [8:0]   col;
    reg [10:0]  xacc;
    reg         in_window;
    wire [11:0] next2 = {1'b0, cx} + 12'd2;
    wire [11:0] xsum = {1'b0, xacc} + {1'b0, src_w};
    reg [31:0]  pair;
    reg         half, visible;

    always @(posedge clk_pixel) begin
        if (next2 == {1'b0, x0}) begin
            col <= 9'd0;
            xacc <= 11'd0;
            in_window <= 1'b1;
        end else if (in_window) begin
            if (next2 == {1'b0, x0} + {1'b0, w})
                in_window <= 1'b0;
            else if (xsum >= {1'b0, w}) begin
                xacc <= xsum - {1'b0, w};
                col <= col + 9'd1;
            end else
                xacc <= xsum[10:0];
        end
        pair <= lbuf[{cur_bank, col[7:1]}];
        half <= col[0];
        visible <= in_window && cur_vis;
        if (pixel_reset) begin
            in_window <= 1'b0;
            visible <= 1'b0;
        end
    end

    wire [14:0] shown = half ? pair[30:16] : pair[14:0];
    // Without a running game the whole screen says why: blue waiting for a
    // game, green loading one, red the file could not be used.
    wire [23:0] game_rgb =
        p_status == 2'd0 ? 24'h000055 :
        p_status == 2'd1 ? 24'h005500 :
        p_status == 2'd2 ? 24'h550000 :
        visible ? {shown[14:10], shown[14:12], shown[9:5], shown[9:7],
                   shown[4:0], shown[4:2]} : 24'h000000;

    // ---- the Companion's overlay ----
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

    // The overlay centres itself on the sync pulses it is given. These are
    // placed so that its window lands in the middle of the screen.
    wire [10:0] osd_hs = p_small ? FRAME_W / 2 + 512 : FRAME_W / 2 + 640;
    wire [9:0]  osd_vs = p_small ? FRAME_H / 2 + 300 : FRAME_H / 2 + 360;
    wire ohs = cx >= osd_hs && cx < osd_hs + 11'd40;
    wire ovs = !(cy >= osd_vs && cy < osd_vs + 10'd5);

    wire [5:0] r, g, b;
    osd_u8g2 osd (
        .clk(clk_pixel), .reset(pixel_reset),
        .data_in_strobe(p_strobe), .data_in_start(o_start), .data_in(o_data),
        .hs(ohs), .vs(ovs),
        .r_in(game_rgb[23:18]), .g_in(game_rgb[15:10]), .b_in(game_rgb[7:2]),
        .r_out(r), .g_out(g), .b_out(b), .osd_status()
    );
    assign rgb = {r, r[5:4], g, g[5:4], b, b[5:4]};
endmodule
