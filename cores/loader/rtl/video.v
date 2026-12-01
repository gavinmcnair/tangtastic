// 720p timing, the menu picture and the companion's on-screen overlay.
// rgb, de, hsync and vsync come out aligned with each other.
module video #(
    parameter FONT = "gen/font.hex"
) (
    input  wire        clk,          // pixel clock, 74.25 MHz
    input  wire        reset,

    input  wire [3:0]  text_we,
    input  wire [9:0]  text_addr,
    input  wire [31:0] text_wdata,
    input  wire [5:0]  band_row,
    input  wire        band_glide,
    input  wire [5:0]  status_row,
    input  wire [23:0] background,
    input  wire [31:0] banner,
    input  wire [31:0] topline,
    input  wire [31:0] visual,
    input  wire [31:0] levels,
    input  wire        ball_put,     // the ball plane's: see vis_balls.v
    input  wire [7:0]  ball_at,
    input  wire [31:0] ball_word,
    output wire        ball_pending,
    input  wire        clk_audio,
    input  wire [15:0] audio_left,
    input  wire [15:0] audio_right,

    input  wire        osd_strobe,
    input  wire        osd_start,
    input  wire [7:0]  osd_data,

    output wire        frame_tick,   // once a frame, after the last line
    output reg  [23:0] rgb,
    output reg         de,
    output reg         hsync,
    output reg         vsync
);
    wire [10:0] x;
    wire [9:0]  y;
    wire        t_de, t_hsync, t_vsync;
    video_timing timing (.clk(clk), .reset(reset), .x(x), .y(y),
                         .de(t_de), .hsync(t_hsync), .vsync(t_vsync));

    assign frame_tick = (x == 11'd0) && (y == 10'd720);

    wire [23:0] menu_rgb;
    text_video #(.FONT(FONT)) menu (.clk(clk), .x(x), .y(y),
        .text_we(text_we), .text_addr(text_addr), .text_wdata(text_wdata),
        .band_row(band_row), .band_glide(band_glide), .status_row(status_row),
        .background(background), .banner(banner),
        .topline(topline), .visual(visual),
        .levels(levels),
        .ball_put(ball_put), .ball_at(ball_at), .ball_word(ball_word),
        .ball_pending(ball_pending),
        .clk_audio(clk_audio), .left(audio_left), .right(audio_right), .rgb(menu_rgb));

    // The overlay centres itself on the sync pulses it is given, counting
    // from the start of the horizontal one. This pulse is placed (instead of
    // the real sync) so that its window lands in the middle of the picture.
    localparam OSD_SYNC_X = 11'd1465;

    // the picture arrives nine clocks after x/y: delay the strobes to match
    reg [8:0] de_d, hs_d, vs_d, ohs_d;
    always @(posedge clk) begin
        de_d <= {de_d[7:0], t_de};
        hs_d <= {hs_d[7:0], t_hsync};
        vs_d <= {vs_d[7:0], t_vsync};
        ohs_d <= {ohs_d[7:0], (x >= OSD_SYNC_X) && (x < OSD_SYNC_X + 11'd40)};
    end

    wire [5:0] r, g, b;
    osd_u8g2 osd (
        .clk(clk), .reset(reset),
        .data_in_strobe(osd_strobe), .data_in_start(osd_start), .data_in(osd_data),
        .hs(ohs_d[8]), .vs(vs_d[8]),
        .r_in(menu_rgb[23:18]), .g_in(menu_rgb[15:10]), .b_in(menu_rgb[7:2]),
        .r_out(r), .g_out(g), .b_out(b)
    );

    always @(posedge clk) begin
        rgb <= {r, r[5:4], g, g[5:4], b, b[5:4]};
        de <= de_d[8];
        hsync <= hs_d[8];
        vsync <= vs_d[8];
    end
endmodule
