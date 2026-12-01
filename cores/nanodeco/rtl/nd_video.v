// HDMI output of the Data East core: upstream's src/tang_video.v (GPL-3.0) with
// its text menu replaced by a plain status screen and the system's overlay.
//
// * 640x480 at 60 Hz (800x525, 25.2 MHz, CEA-861 VIC 1).
// * The game's pixel enable is set by the top level so that one arcade frame
//   lasts exactly one HDMI frame (60 Hz, the game runs 4.4 % faster than the
//   board). A 16 line buffer is enough; there is no frame buffer.
// * 2.5x horizontally (256 -> 640), 2x vertically (240 -> 480).
// * Status screen while no game runs: blue = waiting for a game, a white bar =
//   loading, red = the file is not a game for this system.
// * 48 kHz audio in HDMI data islands (hdmi_lite, from UzeTang).

module nd_video(
    // game clock domain
    input             clk,
    input             pxl_cen,
    input       [3:0] red, green, blue,
    input             LHBL, LVBL,
    input signed [15:0] snd,
    input       [1:0] status,       // 0 waiting, 1 loading, 2 bad file, 3 running
    input       [5:0] progress,     // 0..32 progress bar while loading

    // overlay bytes from the system (game clock domain)
    input             osd_strobe,
    input             osd_start,
    input       [7:0] osd_data,

    // HDMI clocks
    input             clk_pixel,
    input             clk_tmds,
    input             hdmi_rst,

    output      [2:0] tmds_d_p, tmds_d_n,
    output            tmds_clk_p, tmds_clk_n
);

// ---------------------------------------------------------------------------
// Game side: write the current line into the line buffer
reg  [7:0] wr_x      = 0;
reg  [3:0] wr_line   = 0;   // arcade line number, mod 16
reg        lhbl_l    = 0, lvbl_l = 0;
reg        frame_tog = 0;   // toggles at the start of each active frame
wire       wr_en = pxl_cen & LHBL & LVBL;

always @(posedge clk) begin
    if( pxl_cen ) begin
        lhbl_l <= LHBL;
        lvbl_l <= LVBL;
        if( LHBL ) wr_x <= wr_x + 8'd1;
        if( LHBL & ~lhbl_l ) wr_x <= 8'd1;             // first pixel written with x=0 below
        if( ~LHBL & lhbl_l & LVBL ) wr_line <= wr_line + 4'd1;
        if( LVBL & ~lvbl_l ) begin
            wr_line   <= 0;
            frame_tog <= ~frame_tog;
        end
    end
end

wire [7:0] wr_xe = (LHBL & ~lhbl_l) ? 8'd0 : wr_x;

reg  [11:0] linebuf[0:4095];    // 16 lines of 256 pixels, 4:4:4 RGB
reg  [11:0] lb_q;
reg  [11:0] lb_ra;

always @(posedge clk) if( wr_en ) linebuf[{wr_line, wr_xe}] <= { red, green, blue };
always @(posedge clk_pixel) lb_q <= linebuf[lb_ra];

// ---------------------------------------------------------------------------
// HDMI side
wire [9:0] cx, cy;

// synchronisers
reg [2:0] ftog_s = 0;
reg [1:0] stat_s0 = 0, stat_s = 0;
reg [5:0] prog_s0 = 0, prog_s = 0;
always @(posedge clk_pixel) begin
    ftog_s  <= { ftog_s[1:0], frame_tog };
    stat_s0 <= status;
    stat_s  <= stat_s0;
    prog_s0 <= progress;
    prog_s  <= prog_s0;
end

// At LVBL rising, the first arcade line is about to be drawn. It is complete
// about 2.1 HDMI lines later; the HDMI picture starts 5 lines later, which
// leaves a margin of ~1.5 arcade lines, and the writer stays less than 16
// lines ahead of the reader through the frame.
localparam [9:0] SYNC_X = 10'd4,      // ~synchroniser latency in pixels
                 SYNC_Y = 10'd520;    // five output lines before the active area

reg align_rst = 0;
always @(posedge clk_pixel) begin
    align_rst <= 0;
    // only while a game runs: the picture is left alone while one loads
    if( ftog_s[2] != ftog_s[1] && stat_s == 2'd3 ) begin
        // cx must be within SYNC_X +/- 2, i.e. 2..6 (bit tests, no adders)
        if( cy != SYNC_Y || cx[9:3] != 0 || cx[2:0] == 3'd0 || cx[2:0] == 3'd1 || cx[2:0] == 3'd7 )
            align_rst <= 1;
    end
end

// Pipeline: hdmi_lite registers rgb one clock after it decodes cx, so it
// expects the colour of pixel cx-1. Stage 0 works on pixel cx+1 and the
// result comes out two clocks later, i.e. for pixel cx-1 at that time.
// At cx = 799, stage 0 works on pixel 0 of the next line.
wire       wrap = cx == 10'd799;
wire [9:0] xa = wrap ? 10'd0 : cx + 10'd1;
wire [9:0] ya = cy + { 9'd0, wrap };
// xa < 640 and ya < 480, written as bit tests
wire       in_game = !(xa[9] & (xa[8] | xa[7])) && !ya[9] && ya[8:5] != 4'b1111;

// 2.5x horizontal scaling: arcade pixel src for output pixel xa, with ph
// counting 0..4 over each 5 output pixels (2 arcade pixels)
reg  [7:0] src = 0;
reg  [2:0] ph  = 0;
always @(posedge clk_pixel) begin
    if( cx == 10'd798 ) begin
        src <= 8'd0;
        ph  <= 3'd0;
    end else begin
        ph  <= ph == 3'd4 ? 3'd0 : ph + 3'd1;
        if( ph == 3'd2 || ph == 3'd4 ) src <= src + 8'd1;
    end
end

// progress bar: up to 32 blocks of 8 pixels in the middle of the screen
reg s1_game, s2_game, s1_bar, s2_bar;
always @(posedge clk_pixel) begin
    // stage 1
    lb_ra   <= { ya[4:1], src };
    s1_game <= in_game;
    s1_bar  <= ya[9:4] == 6'd15 && xa[9:3] >= 7'd24 && xa[9:3] < {1'b0, prog_s} + 7'd24;
    // stage 2
    s2_game <= s1_game;
    s2_bar  <= s1_bar;
end

reg [23:0] rgb;
always @(*) begin
    case( stat_s )
        2'd3:    rgb = s2_game ? { {2{lb_q[11:8]}}, {2{lb_q[7:4]}}, {2{lb_q[3:0]}} } : 24'd0;
        2'd2:    rgb = 24'h601010;
        2'd1:    rgb = s2_bar ? 24'hffffff : 24'h102040;
        default: rgb = 24'h102040;
    endcase
end

wire [23:0] rgb_osd;
nd_osd u_osd(
    .clk            ( clk        ),
    .data_in_strobe ( osd_strobe ),
    .data_in_start  ( osd_start  ),
    .data_in        ( osd_data   ),
    .clk_pixel      ( clk_pixel  ),
    .cx             ( cx         ),
    .cy             ( cy         ),
    .rgb_in         ( rgb        ),
    .rgb_out        ( rgb_osd    )
);

// ---------------------------------------------------------------------------
// Audio over HDMI: 48 kHz clock in the pixel domain (25.2 MHz / 525, exact,
// so the ACR values N 6144 / CTS 25200 are exact too), sample handshake with
// the game domain
reg  [9:0] adiv = 0;
reg        clk_audio = 0;
always @(posedge clk_pixel) begin
    adiv <= adiv == 10'd524 ? 10'd0 : adiv + 10'd1;  // 25.2 MHz / 525 = 48 kHz
    if( adiv == 10'd0   ) clk_audio <= 1'b1;
    if( adiv == 10'd262 ) clk_audio <= 1'b0;
end

reg        areq = 0, aack = 0;
reg  [2:0] areq_s = 0, aack_s = 0;
reg signed [15:0] snd_hold, snd_px;
always @(posedge clk) begin
    areq_s <= { areq_s[1:0], areq };
    if( areq_s[2] != aack ) begin
        snd_hold <= snd;
        aack     <= areq_s[2];
    end
end
always @(posedge clk_pixel) begin
    aack_s <= { aack_s[1:0], aack };
    if( adiv == 10'd0 && aack_s[2] == areq ) areq <= ~areq;
    if( aack_s[2] == areq ) snd_px <= snd_hold;
end

wire [2:0] tmds;
wire       tmds_clock;

wire [9:0] frame_width, frame_height, screen_width, screen_height;

// HDMI encoder from UzeTang (plain Verilog)
hdmi_lite #(.START_X(SYNC_X), .START_Y(SYNC_Y)) u_hdmi(
    .clk_pixel_x5       ( clk_tmds      ),
    .clk_pixel          ( clk_pixel     ),
    .clk_audio          ( clk_audio     ),
    .reset              ( hdmi_rst | align_rst ),
    .rgb                ( rgb_osd       ),
    .audio_sample_word0 ( snd_px        ),
    .audio_sample_word1 ( snd_px        ),
    .tmds               ( tmds          ),
    .tmds_clock         ( tmds_clock    ),
    .cx                 ( cx            ),
    .cy                 ( cy            ),
    .frame_width        ( frame_width   ),
    .frame_height       ( frame_height  ),
    .screen_width       ( screen_width  ),
    .screen_height      ( screen_height )
);

// As NESTang and every core here on this board
ELVDS_OBUF u_tmds_buf[3:0](
    .I  ( { tmds_clock, tmds }          ),
    .O  ( { tmds_clk_p, tmds_d_p }      ),
    .OB ( { tmds_clk_n, tmds_d_n }      )
);

endmodule
