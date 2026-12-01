// The console's picture on a 1280x720 screen with the Companion's overlay.
//
// Derived from sms_nano_hdmi.sv of the Nano 20K SMSTang fork (GPL-3.0): the
// frame store with two Master System pixels or one Game Gear pixel per word
// and the colour coding are its design. The scaler, line buffer, status
// screens, overlay and frame synchronisation were written for this project.
//
// The console draws into a frame store; this module reads it one source line
// ahead, during horizontal blanking. The HDMI frame lasts exactly as long as a
// console frame (see sms_ce.sv), and the console is started at a fixed point
// of it (frame_sms / frame_gg), so that the screen is always read a few lines
// behind the console and never sees half of two pictures.
//
// Master System: 256 x 192/224/240 to 960 x 720. Game Gear: 160 x 144 to
// 800 x 720 (five times, exact).
module sms_video #(
    parameter integer FRAME_W = 1661,
    parameter integer FRAME_H = 746
) (
    // system clock side: the console
    input  wire        clk,
    input  wire        run,
    input  wire        gg,
    input  wire        ce_pix,
    input  wire [8:0]  x,
    input  wire [8:0]  y,
    input  wire [8:0]  height,
    input  wire [7:0]  gg_top,
    input  wire [11:0] color,        // {blue, green, red}
    input  wire [1:0]  zoom,         // screen size: 0 1280x720, 1 1024x600, 2 800x480
    input  wire        loading,
    input  wire        load_error,
    output wire        frame_sms,    // pulse: start a Master System frame now
    output wire        frame_gg,     // pulse: start a Game Gear frame now

    // overlay bytes from the Companion
    input  wire        osd_strobe,
    input  wire        osd_start,
    input  wire [7:0]  osd_data,
    output reg         osd_opened,   // pulse: the overlay has been shown

    // pixel clock side
    input  wire        clk_pixel,
    input  wire        pixel_reset,
    input  wire [10:0] cx,
    input  wire [9:0]  cy,
    output wire [23:0] rgb           // one clock behind cx / cy
);
    // where in the HDMI frame the console is released: 8 console lines before
    // the top of the picture; 32 for the Game Gear, whose window starts 24
    // lines down
    localparam [9:0] SYNC_SMS = FRAME_H - 23;
    localparam [9:0] SYNC_GG = FRAME_H - 91;
    // the smaller screens (zoom 1, 2): the picture is smaller and starts lower,
    // so the console is released earlier (SMS) to keep the screen's read of the
    // frame store behind the console's write even in 224 and 240 line modes
    // (reader slope H/lines must not fall far below the console's 2.85 screen
    // lines a line: 576/240 = 2.4 and 432/240 = 1.8 need a lead of 125 and 250)
    localparam [9:0] SYNC_SMS_Z1 = FRAME_H - 125;
    localparam [9:0] SYNC_SMS_Z2 = FRAME_H - 250;

    // The console's colours are two bits per channel (stored as 6 bits), plus
    // the fixed colours of the older TMS9918 modes.
    function automatic [6:0] encode_color(input [11:0] c);
        case (c)
            12'h4A2: encode_color = 7'd64;
            12'h7E6: encode_color = 7'd65;
            12'hF55: encode_color = 7'd66;
            12'hF88: encode_color = 7'd67;
            12'h55D: encode_color = 7'd68;
            12'hFF4: encode_color = 7'd69;
            12'h55F: encode_color = 7'd70;
            12'h88F: encode_color = 7'd71;
            12'h5DD: encode_color = 7'd72;
            12'h8DE: encode_color = 7'd73;
            12'h4B2: encode_color = 7'd74;
            12'hA6B: encode_color = 7'd75;
            12'hBBB: encode_color = 7'd76;
            default: encode_color = {1'b0, c[11:10], c[7:6], c[3:2]};
        endcase
    endfunction

    // ---- writing, in the system clock ----
    reg [13:0] frame [0:30719];
    reg [6:0]  first_pixel;
    wire       sms_write = run && ce_pix && !gg && x >= 9'd1 && x <= 9'd256 &&
                           y < 9'd240 && !x[0];
    wire       gg_write  = run && ce_pix && gg && x > 9'd48 && x <= 9'd208 &&
                           y >= {1'b0, gg_top} && y < {1'b0, gg_top} + 9'd144;
    wire [7:0] gg_row = y[7:0] - gg_top;
    wire [6:0] sms_pair = x[7:1] - 7'd1;
    wire [14:0] write_addr = gg ?
        ({7'd0, gg_row} << 7) + ({7'd0, gg_row} << 5) + {6'd0, x - 9'd49} :
        {y[7:0], sms_pair};
    wire [13:0] write_data = gg ? {2'b00, color} : {encode_color(color), first_pixel};

    // (one stage between the raster counter and the block RAM, for timing)
    reg        store;
    reg [14:0] store_addr;
    reg [13:0] store_data;
    always @(posedge clk) begin
        store <= sms_write || gg_write;
        store_addr <= write_addr;
        store_data <= write_data;
        if (store) frame[store_addr] <= store_data;
        if (ce_pix && x[0]) first_pixel <= encode_color(color);
    end

    // ---- frame start pulses, from the pixel clock to the system clock ----
    reg t_sms = 1'b0, t_gg = 1'b0;
    reg [9:0] sync_sms = SYNC_SMS;
    always @(posedge clk_pixel)
        if (cx == 11'd0) begin
            if (cy == sync_sms) t_sms <= !t_sms;
            if (cy == SYNC_GG) t_gg <= !t_gg;
        end
    reg [2:0] s_sms = 3'd0, s_gg = 3'd0;
    always @(posedge clk) begin
        s_sms <= {s_sms[1:0], t_sms};
        s_gg <= {s_gg[1:0], t_gg};
    end
    assign frame_sms = s_sms[2] ^ s_sms[1];
    assign frame_gg = s_gg[2] ^ s_gg[1];

    // ---- slowly changing signals, to the pixel clock ----
    reg [4:0] m1 = 5'd0, m2 = 5'd0;
    reg [1:0] z1 = 2'd0, z2 = 2'd0;
    always @(posedge clk_pixel) begin
        m1 <= {run, gg, height == 9'd224, height == 9'd240, load_error};
        m2 <= m1;
        z1 <= zoom;
        z2 <= z1;
    end
    wire p_run = m2[4], p_gg = m2[3], p_224 = m2[2], p_240 = m2[1], p_error = m2[0];
    reg l1 = 1'b0, p_loading = 1'b0;
    always @(posedge clk_pixel) begin
        l1 <= loading;
        p_loading <= l1;
    end

    // ---- reading and scaling ----
    // the picture's place on the 1280x720 screen: zoom 0 is the whole screen,
    // 1 the top left 1024x600 and 2 the top left 800x480 (Game Gear: whole
    // multiples, 5x 4x 3x; Master System: 3.75x 3x 2.25x). osd_x/osd_y are the
    // middle of the picture, where the overlay is centred.
    reg [10:0] win_left, win_w, osd_x;
    reg [9:0]  win_top, win_h, osd_y;
    always @(posedge clk_pixel) begin
        case ({z2 == 2'd3 ? 2'd0 : z2, p_gg})
            3'b001: begin win_left <= 11'd240; win_w <= 11'd800; win_top <= 10'd0;  win_h <= 10'd720; end
            3'b010: begin win_left <= 11'd128; win_w <= 11'd768; win_top <= 10'd12; win_h <= 10'd576; end
            3'b011: begin win_left <= 11'd192; win_w <= 11'd640; win_top <= 10'd12; win_h <= 10'd576; end
            3'b100: begin win_left <= 11'd112; win_w <= 11'd576; win_top <= 10'd24; win_h <= 10'd432; end
            3'b101: begin win_left <= 11'd160; win_w <= 11'd480; win_top <= 10'd24; win_h <= 10'd432; end
            default: begin win_left <= 11'd160; win_w <= 11'd960; win_top <= 10'd0; win_h <= 10'd720; end
        endcase
        osd_x <= win_left + (win_w >> 1);
        osd_y <= {1'b0, win_top} + (win_h >> 1);
        sync_sms <= z2 == 2'd1 ? SYNC_SMS_Z1 : z2 == 2'd2 ? SYNC_SMS_Z2 : SYNC_SMS;
    end
    wire [10:0] src_w    = p_gg ? 11'd160 : 11'd256;
    wire [10:0] src_h    = p_gg ? 11'd144 : p_224 ? 11'd224 : p_240 ? 11'd240 :
                           11'd192;

    // the source line of the next screen line, found during blanking
    reg [7:0]  row;
    reg [10:0] yacc;
    // pre_line: the line on which the first source line is set up. The
    // picture's lines are win_top .. win_end - 1.
    reg [9:0]  win_end, pre_line;
    always @(posedge clk_pixel) begin
        win_end <= win_top + win_h;
        pre_line <= (win_top == 10'd0) ? FRAME_H - 1 : win_top - 10'd1;
    end
    wire       last_line = cy == pre_line;
    wire       in_rows = cy >= win_top && cy < win_end - 10'd1;
    wire       next_visible = last_line || in_rows;
    wire [10:0] ysum = yacc + src_h;

    reg        fetching;
    reg [7:0]  fetch_i;
    reg        fetched_valid;
    reg [7:0]  fetched_i;
    reg [13:0] frame_q;
    reg [13:0] line [0:159];
    wire [7:0] words = p_gg ? 8'd160 : 8'd128;
    wire [14:0] read_addr = p_gg ?
        ({7'd0, row} << 7) + ({7'd0, row} << 5) + {7'd0, fetch_i} :
        {row, fetch_i[6:0]};

    always @(posedge clk_pixel) begin
        if (cx == 11'd1280) begin
            if (last_line) begin
                row <= 8'd0;
                yacc <= 11'd0;
            end else if (in_rows) begin
                if (ysum >= {1'b0, win_h}) begin
                    yacc <= ysum - {1'b0, win_h};
                    row <= row + 8'd1;
                end else
                    yacc <= ysum;
            end
        end
        if (cx == 11'd1282 && next_visible) begin
            fetching <= 1'b1;
            fetch_i <= 8'd0;
        end else if (fetching) begin
            if (fetch_i == words - 8'd1) fetching <= 1'b0;
            fetch_i <= fetch_i + 8'd1;
        end
        frame_q <= frame[read_addr];
        fetched_valid <= fetching;
        fetched_i <= fetch_i;
        if (fetched_valid) line[fetched_i] <= frame_q;
        if (pixel_reset) begin
            fetching <= 1'b0;
            row <= 8'd0;
            yacc <= 11'd0;
        end
    end

    // col / in_window describe the pixel after the one cx names
    reg [7:0]  col;
    reg [10:0] xacc;
    reg        in_window;
    wire [11:0] next2 = {1'b0, cx} + 12'd2;
    wire [10:0] xsum = xacc + src_w;
    reg [13:0] pair;
    reg        half, visible;

    always @(posedge clk_pixel) begin
        if (next2 == {1'b0, win_left}) begin
            col <= 8'd0;
            xacc <= 11'd0;
            in_window <= 1'b1;
        end else if (in_window) begin
            if (next2 == {1'b0, win_left} + {1'b0, win_w})
                in_window <= 1'b0;
            else if (xsum >= win_w) begin
                xacc <= xsum - win_w;
                col <= col + 8'd1;
            end else
                xacc <= xsum;
        end
        pair <= line[p_gg ? col : {1'b0, col[7:1]}];
        half <= col[0];
        visible <= in_window && cy >= win_top && cy < win_end;
        if (pixel_reset) begin
            in_window <= 1'b0;
            visible <= 1'b0;
        end
    end

    wire [6:0] code = half ? pair[13:7] : pair[6:0];
    reg [11:0] sms_color;
    always @* begin
        case (code)
            7'd64: sms_color = 12'h4A2;
            7'd65: sms_color = 12'h7E6;
            7'd66: sms_color = 12'hF55;
            7'd67: sms_color = 12'hF88;
            7'd68: sms_color = 12'h55D;
            7'd69: sms_color = 12'hFF4;
            7'd70: sms_color = 12'h55F;
            7'd71: sms_color = 12'h88F;
            7'd72: sms_color = 12'h5DD;
            7'd73: sms_color = 12'h8DE;
            7'd74: sms_color = 12'h4B2;
            7'd75: sms_color = 12'hA6B;
            7'd76: sms_color = 12'hBBB;
            default: sms_color = {{2{code[5:4]}}, {2{code[3:2]}}, {2{code[1:0]}}};
        endcase
    end
    wire [11:0] shown = p_gg ? pair[11:0] : sms_color;

    // Without a running console the whole screen says why: blue waiting for a
    // cartridge, green loading one, red it could not be used.
    wire [23:0] game_rgb =
        !p_run ? (p_error ? 24'h550000 : p_loading ? 24'h005500 : 24'h000055) :
        visible ? {{2{shown[3:0]}}, {2{shown[7:4]}}, {2{shown[11:8]}}} : 24'h000000;

    // ---- the Companion's overlay ----
    reg       o_toggle = 1'b0, o_start;
    reg [7:0] o_data;
    reg       o_cmd_enable, o_first;
    always @(posedge clk) begin
        osd_opened <= 1'b0;
        if (osd_strobe) begin
            o_toggle <= !o_toggle;
            o_start <= osd_start;
            o_data <= osd_data;
            if (osd_start) begin
                o_cmd_enable <= osd_data == 8'd1;
                o_first <= 1'b1;
            end else begin
                o_first <= 1'b0;
                if (o_cmd_enable && o_first && osd_data[0]) osd_opened <= 1'b1;
            end
        end
    end
    reg [2:0] o_sync = 3'd0;
    always @(posedge clk_pixel) o_sync <= {o_sync[1:0], o_toggle};
    wire p_strobe = o_sync[2] ^ o_sync[1];

    // The overlay centres itself on the sync pulses it is given. These are
    // placed so that its window lands in the middle of the picture.
    // (zoom 0: the middle of the 1280x720 screen, as before)
    reg [10:0] OSD_HS;                                      // x - W/2 mod W
    reg [9:0]  OSD_VS;                                      // y - H/2 mod H
    always @(posedge clk_pixel) begin
        OSD_HS <= FRAME_W / 2 + osd_x;
        OSD_VS <= FRAME_H / 2 + osd_y;
    end
    wire ohs = cx >= OSD_HS && cx < OSD_HS + 11'd40;
    wire ovs = !(cy >= OSD_VS && cy < OSD_VS + 10'd5);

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
