// HDMI picture, in the pixel clock domain: the 160x144 Game Boy picture scaled
// into the 1280x720 (or 720x480) frame, DMG palettes / GBC colour correction,
// status messages while no game runs, and the companion's overlay.
//
// The line fetch (requests to memsys, line buffer read) and the pipeline are
// after open-pocket-gbc's video_out.sv (GPL-3.0).
//
// rgb is valid in the cycle in which cx/cy name that pixel (position computed
// LAT = 6 clocks ahead).
//
// "screen" places the picture for smaller screens that show only the top left
// part of a 1280x720 signal (a 1024x600 display here did exactly that):
//   0 1280x720  5x     1 1024x768  5x     2 1024x600  4x     3 800x480  3x
module gb_video #(
    parameter P480 = 0,                    // 1: 720x480 output
    parameter TEXT_FILE = "text.hex"
) (
    input  wire        clk,
    input  wire [10:0] cx,
    input  wire [9:0]  cy,
    output reg  [23:0] rgb,

    // line fetch (memsys)
    output reg         line_req_tgl,
    output reg  [7:0]  line_req_no,
    output reg         vs_tgl,
    output reg  [7:0]  lb_addr,
    input  wire [31:0] lb_q,

    // settings and state from the clk_sys domain, quasi static
    input  wire        is_gbc,
    input  wire [2:0]  dmg_palette,
    input  wire        raw_colour,
    input  wire [1:0]  filter,         // 0 sharp, 1 grid, 2 scanlines
    input  wire [1:0]  screen,
    input  wire        show_game,      // 0: show the status screen
    input  wire [2:0]  message,        // line of rtl text ROM

    // companion overlay (osd_overlay), written in clk_sys
    input  wire        clk_sys,
    input  wire        reset_sys,
    input  wire        osd_strobe,
    input  wire        osd_start,
    input  wire [7:0]  osd_data,
    output wire        osd_enabled
);
    localparam LAT = 6;

    // ------------------------------------------------------------ settings
    reg [11:0] set1, set2;
    always @(posedge clk) begin
        set1 <= {message, show_game, screen, filter, raw_colour, dmg_palette};
        set2 <= set1;
    end
    reg       gbc1, gbc2;
    always @(posedge clk) begin gbc1 <= is_gbc; gbc2 <= gbc1; end

    wire [2:0] s_pal    = set2[2:0];
    wire       s_raw    = set2[3];
    wire [1:0] s_filter = set2[5:4];
    wire [1:0] s_screen = set2[7:6];
    wire       s_game   = set2[8];
    wire [2:0] s_msg    = set2[11:9];

    // ------------------------------------------------------------ geometry
    reg [10:0] gx0, gw, osd_x0;
    reg [9:0]  gy0, gh, osd_y0;
    reg [2:0]  smax, osd_scale;     // game: scale - 1
    always @(posedge clk) begin
        if (P480) begin
            gx0 <= 11'd120; gy0 <= 10'd24; gw <= 11'd480; gh <= 10'd432; smax <= 3'd2;
            osd_x0 <= 11'd168; osd_y0 <= 10'd144; osd_scale <= 3'd3;
        end else case (s_screen)
            2'd1: begin
                gx0 <= 11'd112; gy0 <= 10'd0; gw <= 11'd800; gh <= 10'd720; smax <= 3'd4;
                osd_x0 <= 11'd256; osd_y0 <= 10'd232; osd_scale <= 3'd4;
            end
            2'd2: begin
                gx0 <= 11'd192; gy0 <= 10'd12; gw <= 11'd640; gh <= 10'd576; smax <= 3'd3;
                osd_x0 <= 11'd256; osd_y0 <= 10'd172; osd_scale <= 3'd4;
            end
            2'd3: begin
                gx0 <= 11'd160; gy0 <= 10'd24; gw <= 11'd480; gh <= 10'd432; smax <= 3'd2;
                osd_x0 <= 11'd208; osd_y0 <= 10'd144; osd_scale <= 3'd3;
            end
            default: begin
                gx0 <= 11'd240; gy0 <= 10'd0; gw <= 11'd800; gh <= 10'd720; smax <= 3'd4;
                osd_x0 <= 11'd384; osd_y0 <= 10'd232; osd_scale <= 3'd4;
            end
        endcase
    end

    // horizontal events in the blanking interval, last line of the frame
    localparam [10:0] H_ROW  = P480 ? 11'd730 : 11'd1290;
    localparam [10:0] H_REQ  = P480 ? 11'd740 : 11'd1300;
    localparam [10:0] H_LINE = P480 ? 11'd850 : 11'd1640;
    localparam [9:0]  V_LAST = P480 ? 10'd524 : 10'd749;

    // the position being computed, LAT ahead of cx: a register, so that the
    // comparisons below start from one (at cx = 0 it still holds the last
    // position of the line before, which nothing below looks for)
    reg [10:0] X;
    always @(posedge clk) X <= cx + 11'd7;
    wire [9:0] Y = cy;

    // edges derived from the geometry, kept in registers
    reg [10:0] gx_end, text_x0;
    reg [9:0]  gy_end, text_y0, req0_line, vs_line;
    always @(posedge clk) begin
        gx_end    <= gx0 + gw;
        gy_end    <= gy0 + gh;
        text_x0   <= gx0 + (gw >> 1) - 11'd256;
        text_y0   <= gy0 + (gh >> 1) - 10'd32;
        req0_line <= (gy0 == 10'd0) ? V_LAST - 10'd4 : gy0 - 10'd3;
        vs_line   <= (gy0 == 10'd0) ? V_LAST - 10'd14 : gy0 - 10'd10;
    end

    // the toggles must start known (they do in the FPGA; a simulator needs it)
    initial begin
        line_req_tgl = 1'b0;
        vs_tgl = 1'b0;
    end

    // ---- per line
    reg [7:0] gb_row;
    reg [2:0] sub_y;
    reg       row_vis;
    reg [9:0] Yn;                       // the next line (cy holds for a line)
    always @(posedge clk) Yn <= (cy == V_LAST) ? 10'd0 : cy + 10'd1;
    reg [7:0] nrow;
    reg [2:0] nsub;

    always @(posedge clk) begin
        if (cx == H_ROW) begin
            if (Yn == gy0) begin
                nrow <= 8'd0; nsub <= 3'd0;
            end else if (nsub == smax) begin
                nrow <= nrow + 8'd1; nsub <= 3'd0;
            end else
                nsub <= nsub + 3'd1;
        end
        if (cx == H_REQ) begin
            // line k+1 is asked for at the first sub line of line k; line 0
            // a little before the picture starts
            if (Yn >= gy0 && Yn < gy_end && nsub == 3'd0 && nrow < 8'd143) begin
                line_req_no  <= nrow + 8'd1;
                line_req_tgl <= ~line_req_tgl;
            end
            if (Yn == req0_line) begin
                line_req_no  <= 8'd0;
                line_req_tgl <= ~line_req_tgl;
            end
            if (Yn == vs_line)
                vs_tgl <= ~vs_tgl;
        end
        if (cx == H_LINE) begin
            gb_row  <= nrow;
            sub_y   <= nsub;
            row_vis <= (Yn >= gy0) && (Yn < gy_end);
        end
    end

    // ---- status text: 32 characters of 16x16 pixels, two lines
    // left of / above the text the differences wrap round to large values, so
    // their upper bits alone say whether the position is inside
    wire [10:0] tx = X - text_x0;
    wire [9:0]  ty = Y - text_y0;
    wire        t_cols = tx[10:9] == 2'd0;
    wire        t_line0 = ty[9:4] == 6'd0;
    wire        t_line1 = ty[9:4] == 6'd2;

    (* syn_ramstyle = "block_ram" *) reg [7:0] text_rom [0:2047];
    initial $readmemh(TEXT_FILE, text_rom);

    reg [10:0] text_addr;
    reg        text_on1, text_on2;
    reg [2:0]  tbit1, tbit2;
    reg [7:0]  text_q;

    // ---- per pixel
    reg [7:0] gb_col;
    reg [2:0] sub_x;
    reg       col_vis;

    // stage 1
    always @(posedge clk) begin
        if (X == gx0) begin
            gb_col <= 8'd0; sub_x <= 3'd0; col_vis <= 1'b1;
        end else begin
            if (X == gx_end) col_vis <= 1'b0;
            if (sub_x == smax) begin
                sub_x <= 3'd0; gb_col <= gb_col + 8'd1;
            end else
                sub_x <= sub_x + 3'd1;
        end
        text_addr <= {t_line1 ? s_msg : 3'd0, ty[3:1], tx[8:4]};
        text_on1  <= t_cols && (t_line0 || t_line1);
        tbit1     <= tx[3:1];
    end

    // stage 2
    reg vis2, edge2, scan2, sel_hi2;
    always @(posedge clk) begin
        lb_addr  <= {gb_row[0], gb_col[7:1]};
        sel_hi2  <= gb_col[0];
        vis2     <= col_vis & row_vis;
        edge2    <= (sub_x == smax) | (sub_y == smax);
        scan2    <= (sub_y == smax);
        text_q   <= text_rom[text_addr];
        text_on2 <= text_on1;
        tbit2    <= tbit1;
    end

    // stage 3: line buffer data available
    reg vis3, edge3, scan3, sel_hi3, text3;
    always @(posedge clk) begin
        vis3    <= vis2;
        edge3   <= edge2;
        scan3   <= scan2;
        sel_hi3 <= sel_hi2;
        text3   <= text_on2 && text_q[3'd7 - tbit2];
    end

    // stage 4: pixel
    reg vis4, edge4, scan4, text4;
    reg [14:0] pix4;
    always @(posedge clk) begin
        pix4  <= sel_hi3 ? lb_q[30:16] : lb_q[14:0];
        vis4  <= vis3;
        edge4 <= edge3;
        scan4 <= scan3;
        text4 <= text3;
    end

    // stage 5: colour
    wire [23:0] game_rgb;
    gb_color u_color (.pix(pix4), .gbc(gbc2), .pal(s_pal), .raw(s_raw), .rgb(game_rgb));

    reg vis5, edge5, scan5, text5;
    reg [23:0] game5;
    always @(posedge clk) begin
        vis5  <= vis4;
        edge5 <= edge4;
        scan5 <= scan4;
        text5 <= text4;
        game5 <= game_rgb;
    end

    // ---- overlay: valid two clocks after X, delayed to stage 5
    wire osd_box, osd_shadow, osd_pixel;
    osd_overlay u_osd (
        .clk(clk_sys), .reset(reset_sys),
        .data_in_strobe(osd_strobe), .data_in_start(osd_start), .data_in(osd_data),
        .enabled(osd_enabled),
        .pclk(clk), .x(X), .y(Y), .x0(osd_x0), .y0(osd_y0), .scale(osd_scale),
        .in_box(osd_box), .in_shadow(osd_shadow), .pixel(osd_pixel)
    );
    reg [2:0] osd3, osd4, osd5;
    always @(posedge clk) begin
        osd3 <= {osd_box, osd_shadow, osd_pixel};
        osd4 <= osd3;
        osd5 <= osd4;
    end

    // stage 6: compose
    function automatic [23:0] scale34(input [23:0] c);   // x0.75
        scale34 = {c[23:16] - {2'b0, c[23:18]}, c[15:8] - {2'b0, c[15:10]},
                   c[7:0] - {2'b0, c[7:2]}};
    endfunction
    function automatic [23:0] half(input [23:0] c);
        half = {1'b0, c[23:17], 1'b0, c[15:9], 1'b0, c[7:1]};
    endfunction

    localparam [23:0] BORDER = 24'h000000, STATUS_BG = 24'h10281c,
                      STATUS_FG = 24'hc0f0a0;

    reg [23:0] under;
    always @* begin
        if (!vis5)
            under = text5 && !s_game ? STATUS_FG : BORDER;
        else if (!s_game)
            under = text5 ? STATUS_FG : STATUS_BG;
        else case (s_filter)
            2'd1:    under = edge5 ? scale34(game5) : game5;
            2'd2:    under = scan5 ? half(game5) : game5;
            default: under = game5;
        endcase
    end

    // box: darkened picture with a green tint; lit pixels white
    wire [23:0] tint = {3'b000, under[23:19], 8'h40 + {3'b000, under[15:11]},
                        3'b000, under[7:3]};
    always @(posedge clk) begin
        if (osd5[2])      rgb <= osd5[0] ? 24'hffffff : tint;
        else if (osd5[1]) rgb <= half(under);
        else              rgb <= under;
    end
endmodule
