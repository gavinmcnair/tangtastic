// Tang Nano 20K top level: clocks, HDMI output and pins. Only this file uses
// Gowin primitives (the HDMI serialiser files do too). Written for this
// project; the PLL settings are those of the Nano 20K SMSTang fork.
module sms_tn20k_top (
    input  wire        clk,            // 27 MHz crystal

    // Companion (Pico) SPI, the MiSTle "M0S" pins
    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // the SDRAM in the FPGA package: Gowin connects these names by itself
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_wen_n,
    inout  wire [31:0] IO_sdram_dq,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire [3:0]  O_sdram_dqm,

    output wire [5:0]  leds_n,

    output wire        tmds_clk_p,
    output wire        tmds_clk_n,
    output wire [2:0]  tmds_d_p,
    output wire [2:0]  tmds_d_n
);
    // ---- system clock: 64.8 MHz, and the same shifted for the SDRAM ----
    wire clk_sys, lock_sys;
    rPLL #(
        .FCLKIN("27"),
        .DYN_IDIV_SEL("false"),  .IDIV_SEL(4),
        .DYN_FBDIV_SEL("false"), .FBDIV_SEL(11),
        .DYN_ODIV_SEL("false"),  .ODIV_SEL(8),
        .DYN_DA_EN("false"),     .PSDA_SEL("1010"), .DUTYDA_SEL("1000"),
        .DYN_SDIV_SEL(2),
        .CLKFB_SEL("internal"),
        .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"), .CLKOUTD_BYPASS("false"),
        .CLKOUTD_SRC("CLKOUT"),  .CLKOUTD3_SRC("CLKOUT"),
        .CLKOUT_FT_DIR(1'b1),    .CLKOUTP_FT_DIR(1'b1),
        .CLKOUT_DLY_STEP(0),     .CLKOUTP_DLY_STEP(0),
        .DEVICE("GW2AR-18C")
    ) pll_sys (
        .CLKOUT(clk_sys), .LOCK(lock_sys), .CLKOUTP(O_sdram_clk),
        .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clk), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'b1111)
    );

    // ---- HDMI: 371.25 MHz (27 * 55 / 4) and its fifth, 74.25 MHz ----
    wire clk_x5, clk_pixel, lock_hdmi;
    rPLL #(
        .FCLKIN("27"),
        .DYN_IDIV_SEL("false"),  .IDIV_SEL(3),
        .DYN_FBDIV_SEL("false"), .FBDIV_SEL(54),
        .DYN_ODIV_SEL("false"),  .ODIV_SEL(2),
        .DYN_DA_EN("false"),     .PSDA_SEL("0000"), .DUTYDA_SEL("1000"),
        .DYN_SDIV_SEL(2),
        .CLKFB_SEL("internal"),
        .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"), .CLKOUTD_BYPASS("false"),
        .CLKOUTD_SRC("CLKOUT"),  .CLKOUTD3_SRC("CLKOUT"),
        .CLKOUT_FT_DIR(1'b1),    .CLKOUTP_FT_DIR(1'b1),
        .CLKOUT_DLY_STEP(0),     .CLKOUTP_DLY_STEP(0),
        .DEVICE("GW2AR-18C")
    ) pll_hdmi (
        .CLKOUT(clk_x5), .LOCK(lock_hdmi), .CLKOUTP(), .CLKOUTD(), .CLKOUTD3(),
        .RESET(1'b0), .RESET_P(1'b0), .CLKIN(clk), .CLKFB(1'b0),
        .FBDSEL(6'd0), .IDSEL(6'd0), .ODSEL(6'd0),
        .PSDA(4'd0), .DUTYDA(4'd0), .FDLY(4'd0)
    );
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) clkdiv (
        .CLKOUT(clk_pixel), .HCLKIN(clk_x5), .RESETN(lock_hdmi), .CALIB(1'b0)
    );

    // ---- resets: about 2 ms after the PLL has locked ----
    reg [17:0] por = 18'd0;
    reg        reset = 1'b1;
    always @(posedge clk_sys or negedge lock_sys)
        if (!lock_sys) begin
            por <= 18'd0;
            reset <= 1'b1;
        end else if (!por[17])
            por <= por + 18'd1;
        else
            reset <= 1'b0;

    wire pixel_resetn;
    reset_release pixel_release (
        .clk(clk_pixel), .async_resetn(!reset && lock_hdmi),
        .resetn(pixel_resetn)
    );

    wire [10:0] cx;
    wire [9:0]  cy;
    wire [23:0] rgb;
    wire [15:0] audio_left, audio_right;
    wire [5:0]  leds;
    assign leds_n = ~leds;

    sms_machine #(.CONFIG_FILE("../gen/config.hex")) machine (
        .clk(clk_sys), .reset(reset),
        .clk_pixel(clk_pixel), .pixel_reset(!pixel_resetn), .cx(cx), .cy(cy),
        .rgb(rgb), .audio_left(audio_left), .audio_right(audio_right),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .sdram_dq(IO_sdram_dq), .sdram_a(O_sdram_addr), .sdram_ba(O_sdram_ba),
        .sdram_dqm(O_sdram_dqm), .sdram_cs_n(O_sdram_cs_n),
        .sdram_ras_n(O_sdram_ras_n), .sdram_cas_n(O_sdram_cas_n),
        .sdram_we_n(O_sdram_wen_n), .sdram_cke(O_sdram_cke),
        .leds(leds)
    );

    // ---- sound clock: 48 kHz made from the pixel clock ----
    reg [31:0] audio_fraction = 32'd0;
    reg        clk_audio = 1'b0;
    // 2^32 * 2 * 48000 / 74250000
    wire [32:0] audio_next = {1'b0, audio_fraction} + 33'd5553089;
    always @(posedge clk_pixel) begin
        audio_fraction <= audio_next[31:0];
        if (audio_next[32]) clk_audio <= !clk_audio;
    end
    wire [15:0] samples [1:0];
    assign samples[0] = audio_left;
    assign samples[1] = audio_right;

    wire [2:0] tmds;
    wire       tmds_clock;
    // 720p with the frame stretched to 1661 x 746 to run at the console's
    // 59.92 Hz
    hdmi #(
        .VIDEO_ID_CODE(4), .DVI_OUTPUT(0),
        .VIDEO_REFRESH_RATE(59.92223425598778),
        .FRAME_WIDTH_OVERRIDE(1661), .FRAME_HEIGHT_OVERRIDE(746),
        .IT_CONTENT(1), .AUDIO_RATE(48000), .AUDIO_BIT_WIDTH(16),
        .START_X(0), .START_Y(0)
    ) hdmi_out (
        .clk_pixel_x5(clk_x5), .clk_pixel(clk_pixel), .clk_audio(clk_audio),
        .rgb(rgb), .reset(!pixel_resetn), .reset_serializer(!pixel_resetn),
        .audio_sample_word(samples), .tmds(tmds), .tmds_clock(tmds_clock),
        .cx(cx), .cy(cy), .frame_width(), .frame_height()
    );
    ELVDS_OBUF tmds_buffers [3:0] (
        .I({clk_pixel, tmds}), .O({tmds_clk_p, tmds_d_p}),
        .OB({tmds_clk_n, tmds_d_n})
    );
endmodule
