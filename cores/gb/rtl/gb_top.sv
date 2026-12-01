// Top level, Tang Nano 20K. Only this file, the two PLL files and the HDMI
// serializer use Gowin primitives; everything else is in gb_soc.
//
// Build switch VIDEO_480P: 720x480 output (135 MHz serializer) instead of
// 1280x720 (371.25 MHz), for a screen or board that cannot take 720p.
module gb_top (
    input  wire        sys_clk,          // 27 MHz crystal
    input  wire        s1,               // buttons, high when pressed
    input  wire        s2,
    output wire [5:0]  leds_n,

    // companion (Pico) SPI, the MiSTle "M0S" pins
    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    output wire        tmds_clk_p,
    output wire        tmds_clk_n,
    output wire [2:0]  tmds_d_p,
    output wire [2:0]  tmds_d_n,

    // the SDRAM inside the GW2AR-18 package (connected by these names)
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_wen_n,
    output wire [3:0]  O_sdram_dqm,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    inout  wire [31:0] IO_sdram_dq
);
`ifdef VIDEO_480P
    localparam P480 = 1;
`else
    localparam P480 = 0;
`endif

    // ------------------------------------------------------------ clocks
    wire clk_x5, clk_pixel, lock_pixel;
`ifdef VIDEO_480P
    pll_hdmi480 u_pll_hdmi (.clkin(sys_clk), .clkout(clk_x5), .lock(lock_pixel));
`else
    pll_hdmi u_pll_hdmi (.clkin(sys_clk), .clkout(clk_x5), .lock(lock_pixel));
`endif
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) u_clkdiv (
        .CLKOUT(clk_pixel), .HCLKIN(clk_x5), .RESETN(lock_pixel), .CALIB(1'b0)
    );

    wire clk_sys, clk_sys_p, lock_sys;
    pll_gb u_pll_gb (.clock_in(sys_clk), .clk_sys(clk_sys), .clk_sys_p(clk_sys_p),
                     .locked(lock_sys));

    reg [3:0] hrst_cnt = 4'd0;
    reg       hdmi_rst = 1'b1;
    always @(posedge clk_pixel or negedge lock_pixel)
        if (!lock_pixel) begin
            hrst_cnt <= 4'd0;
            hdmi_rst <= 1'b1;
        end else begin
            if (hrst_cnt != 4'hf) hrst_cnt <= hrst_cnt + 4'd1;
            hdmi_rst <= (hrst_cnt != 4'hf);
        end

    // ------------------------------------------------------------ the machine
    wire [10:0] cx;
    wire [9:0]  cy;
    wire [23:0] rgb;
    wire        clk_audio;
    wire [15:0] audio_l, audio_r;
    wire [5:0]  leds;
    assign leds_n = ~leds;

    // Gowin looks for memory files from the folder of the source that reads
    // them, so the build copies them next to the sources (build.sh)
    gb_soc #(
        .P480(P480), .CONFIG_FILE("config.hex"), .TEXT_FILE("text.hex")
    ) u_soc (
        .clk_sys(clk_sys), .clk_sys_p(clk_sys_p), .locked_sys(lock_sys),
        .clk_pixel(clk_pixel), .locked_pixel(lock_pixel),
        .buttons({s2, s1}), .leds(leds),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .O_sdram_clk(O_sdram_clk), .O_sdram_cke(O_sdram_cke),
        .O_sdram_cs_n(O_sdram_cs_n), .O_sdram_cas_n(O_sdram_cas_n),
        .O_sdram_ras_n(O_sdram_ras_n), .O_sdram_wen_n(O_sdram_wen_n),
        .O_sdram_dqm(O_sdram_dqm), .O_sdram_addr(O_sdram_addr),
        .O_sdram_ba(O_sdram_ba), .IO_sdram_dq(IO_sdram_dq),
        .cx(cx), .cy(cy), .rgb(rgb),
        .clk_audio(clk_audio), .audio_l(audio_l), .audio_r(audio_r)
    );

    // ------------------------------------------------------------ HDMI
    logic [15:0] audio_word [1:0];
    assign audio_word[0] = audio_l;
    assign audio_word[1] = audio_r;

    wire [2:0] tmds;
    wire       unused_tmds_clock;
`ifdef VIDEO_480P
    wire [9:0] cx_hdmi;
    assign cx = {1'b0, cx_hdmi};
`else
    wire [10:0] cx_hdmi;
    assign cx = cx_hdmi;
`endif

    hdmi #(
        .VIDEO_ID_CODE(P480 ? 2 : 4), .DVI_OUTPUT(0),
        .VIDEO_REFRESH_RATE(P480 ? 59.94 : 60.0),
        .AUDIO_RATE(48000), .AUDIO_BIT_WIDTH(16),
        .VENDOR_NAME({"MiSTle", 16'd0}), .PRODUCT_DESCRIPTION({"Game Boy", 64'd0})
    ) u_hdmi (
        .clk_pixel_x5(clk_x5), .clk_pixel(clk_pixel), .clk_audio(clk_audio),
        .reset(hdmi_rst), .rgb(rgb), .audio_sample_word(audio_word),
        .tmds(tmds), .tmds_clock(unused_tmds_clock),
        .cx(cx_hdmi), .cy(cy),
        .frame_width(), .frame_height(), .screen_width(), .screen_height()
    );

    // the clock lane is serialized like the data lanes (as in loader/)
    wire tmds_clock;
    OSER10 u_oser_clk (
        .Q(tmds_clock),
        .D0(1'b1), .D1(1'b1), .D2(1'b1), .D3(1'b1), .D4(1'b1),
        .D5(1'b0), .D6(1'b0), .D7(1'b0), .D8(1'b0), .D9(1'b0),
        .PCLK(clk_pixel), .FCLK(clk_x5), .RESET(hdmi_rst)
    );

    ELVDS_OBUF u_obuf_clk (.I(tmds_clock), .O(tmds_clk_p),  .OB(tmds_clk_n));
    ELVDS_OBUF u_obuf_0   (.I(tmds[0]),    .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    ELVDS_OBUF u_obuf_1   (.I(tmds[1]),    .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    ELVDS_OBUF u_obuf_2   (.I(tmds[2]),    .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
endmodule
