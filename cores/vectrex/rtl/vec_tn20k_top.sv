// Tang Nano 20K top level: clocks, HDMI output and pins. Only this file uses
// Gowin primitives (the HDMI serialiser files do too). Written for this
// project after sms/rtl/sms_tn20k_top.sv; the HDMI PLL settings are those of
// the Nano 20K SMSTang fork.
// SPDX-License-Identifier: GPL-3.0-only
module vec_tn20k_top (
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

    // the configuration flash (read only: the system ROM is in it)
    output wire        mspi_cs,
    output wire        mspi_clk,
    output wire        mspi_di,
    inout  wire        mspi_do,
    output wire        mspi_hold,
    output wire        mspi_wp,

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
    // The SDRAM's clock lags by 135 degrees (7.7 ns): a command registered at
    // one edge is taken 7.7 ns later, and CAS latency 2 data are stable from
    // 6.9 ns before the capturing edge (the second after the registering one) to
    // 10 ns after it, for tAC 6 ns and tOH 2.5 ns, before pad and routing
    // delays. Not measured on the board and not covered by a timing constraint;
    // each step of PSDA_SEL below is 22.5 degrees (1.3 ns).

    // ---- 48.6 MHz for the SDRAM, half of it for the machine: 27 * 9 / 5 ----
    wire clk_mem, clk_core, lock_core;
    rPLL #(
        .FCLKIN("27"),
        .DYN_IDIV_SEL("false"),  .IDIV_SEL(4),
        .DYN_FBDIV_SEL("false"), .FBDIV_SEL(8),
        .DYN_ODIV_SEL("false"),  .ODIV_SEL(16),
        .DYN_DA_EN("false"),     .PSDA_SEL("0110"), .DUTYDA_SEL("1000"),
        .DYN_SDIV_SEL(2),
        .CLKFB_SEL("internal"),
        .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"), .CLKOUTD_BYPASS("false"),
        .CLKOUTD_SRC("CLKOUT"),  .CLKOUTD3_SRC("CLKOUT"),
        .CLKOUT_FT_DIR(1'b1),    .CLKOUTP_FT_DIR(1'b1),
        .CLKOUT_DLY_STEP(0),     .CLKOUTP_DLY_STEP(0),
        .DEVICE("GW2AR-18C")
    ) pll_core (
        .CLKOUT(clk_mem), .LOCK(lock_core), .CLKOUTP(O_sdram_clk),
        .CLKOUTD(clk_core), .CLKOUTD3(),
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

    // ---- resets: about 3 ms after the PLL has locked ----
    reg [16:0] por = 17'd0;
    reg        reset = 1'b1;
    always @(posedge clk_core or negedge lock_core)
        if (!lock_core) begin
            por <= 17'd0;
            reset <= 1'b1;
        end else if (!por[16])
            por <= por + 17'd1;
        else
            reset <= 1'b0;

    reg [2:0] mem_sync = 3'b111;
    always @(posedge clk_mem or posedge reset)
        if (reset) mem_sync <= 3'b111;
        else mem_sync <= {mem_sync[1:0], 1'b0};

    reg [2:0] pixel_sync = 3'b111;
    wire pixel_arst = reset || !lock_hdmi;
    always @(posedge clk_pixel or posedge pixel_arst)
        if (pixel_arst) pixel_sync <= 3'b111;
        else pixel_sync <= {pixel_sync[1:0], 1'b0};
    wire pixel_reset = pixel_sync[2];

    wire [10:0] cx;
    wire [9:0]  cy;
    wire [23:0] rgb;
    wire [15:0] audio;
    wire [5:0]  leds;
    assign leds_n = ~leds;

    vec_machine #(.CONFIG_FILE("../gen/config.hex")) machine (
        .clk(clk_core), .reset(reset),
        .clk_mem(clk_mem), .mem_reset(mem_sync[2]),
        .clk_pixel(clk_pixel), .pixel_reset(pixel_reset), .cx(cx), .cy(cy),
        .rgb(rgb), .audio_sample(audio),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .flash_cs_n(mspi_cs), .flash_sck(mspi_clk), .flash_mosi(mspi_di),
        .flash_miso(mspi_do), .flash_hold_n(mspi_hold), .flash_wp_n(mspi_wp),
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
    assign samples[0] = audio;
    assign samples[1] = audio;

    wire [2:0] tmds;
    wire       tmds_clock;
    // standard 1280x720 at 60 Hz (1650 x 750)
    hdmi #(
        .VIDEO_ID_CODE(4), .DVI_OUTPUT(0), .VIDEO_REFRESH_RATE(60.0),
        .IT_CONTENT(1), .AUDIO_RATE(48000), .AUDIO_BIT_WIDTH(16),
        .START_X(0), .START_Y(0)
    ) hdmi_out (
        .clk_pixel_x5(clk_x5), .clk_pixel(clk_pixel), .clk_audio(clk_audio),
        .rgb(rgb), .reset(pixel_reset), .reset_serializer(pixel_reset),
        .audio_sample_word(samples), .tmds(tmds), .tmds_clock(tmds_clock),
        .cx(cx), .cy(cy), .frame_width(), .frame_height()
    );
    ELVDS_OBUF tmds_buffers [3:0] (
        .I({clk_pixel, tmds}), .O({tmds_clk_p, tmds_d_p}),
        .OB({tmds_clk_n, tmds_d_n})
    );
endmodule
