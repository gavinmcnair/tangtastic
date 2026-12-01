// Loader core top level, Tang Nano 20K. Only this file and pll_hdmi.v use
// Gowin primitives.
module top #(
    parameter integer MEMORY_TEST = 0   // 1: the SDRAM test build (soc.v)
) (
    input  wire       clk,            // 27 MHz crystal

    // companion (Pico) SPI, the MiSTle "M0S" pins
    input  wire       spi_csn,
    input  wire       spi_sck,
    input  wire       spi_mosi,
    output wire       spi_miso,
    output wire       spi_irqn,

    output wire       sd_clk,
    inout  wire       sd_cmd,
    inout  wire [3:0] sd_dat,

    // configuration flash (flash.v)
    output wire       mspi_cs,
    output wire       mspi_clk,
    output wire       mspi_di,
    inout  wire       mspi_do,
    output wire       mspi_hold,
    output wire       mspi_wp,

    // the HDMI socket's screen information lines
    inout  wire       ddc_scl,
    inout  wire       ddc_sda,

    output wire [5:0] leds_n,

    output wire       tmds_clk_p,
    output wire       tmds_clk_n,
    output wire [2:0] tmds_d_p,
    output wire [2:0] tmds_d_n,

    // the SDRAM in the package: Gowin places these by their names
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
    // ---- one clock for everything: the 74.25 MHz pixel clock ----
    wire clk_x5, clk_pixel, pll_lock;
    pll_hdmi pll (.clkin(clk), .clkout(clk_x5), .lock(pll_lock));
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) clkdiv (
        .CLKOUT(clk_pixel), .HCLKIN(clk_x5), .RESETN(pll_lock), .CALIB(1'b0)
    );

    // hold reset for about a millisecond after the PLL locks
    reg [16:0] por_count = 17'd0;
    reg        reset = 1'b1;
    always @(posedge clk_pixel or negedge pll_lock)
        if (!pll_lock) begin
            por_count <= 17'd0;
            reset <= 1'b1;
        end else if (!por_count[16])
            por_count <= por_count + 17'd1;
        else
            reset <= 1'b0;

    wire        config_read, de, hsync, vsync, cpu_trap;
    wire [1:0]  mcu_leds;
    wire [2:0]  cpu_leds;
    wire [23:0] rgb;
    wire        clk_audio, hdmi_on;
    wire [3:0]  memory_test;
    wire [15:0] audio_left, audio_right;
    // Gowin looks for memory files from the folder of the source that reads
    // them (rtl/); the simulation, run from loader/, uses soc.v's defaults
    soc #(
        .FLASH_WRITE(1),     // above the first megabyte only, see flash.v
        .MEMORY_TEST(MEMORY_TEST),
        .CONFIG_FILE("../gen/config.hex"),
        .FONT("../gen/font.hex"),
        .FW0("../gen/fw0.hex"), .FW1("../gen/fw1.hex"),
        .FW2("../gen/fw2.hex"), .FW3("../gen/fw3.hex")
    ) soc_i (
        .clk(clk_pixel), .reset(reset),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .flash_cs_n(mspi_cs), .flash_sck(mspi_clk), .flash_io0(mspi_di),
        .flash_io1(mspi_do), .flash_hold_n(mspi_hold), .flash_wp_n(mspi_wp),
        .ddc_scl(ddc_scl), .ddc_sda(ddc_sda),
        .rgb(rgb), .de(de), .hsync(hsync), .vsync(vsync),
        .config_read(config_read), .mcu_leds(mcu_leds),
        .cpu_leds(cpu_leds), .cpu_trap(cpu_trap),
        .clk_audio(clk_audio), .audio_left(audio_left),
        .audio_right(audio_right), .hdmi_on(hdmi_on),
        .sdram_clk(O_sdram_clk), .sdram_cke(O_sdram_cke),
        .sdram_cs_n(O_sdram_cs_n), .sdram_ras_n(O_sdram_ras_n),
        .sdram_cas_n(O_sdram_cas_n), .sdram_wen_n(O_sdram_wen_n),
        .sdram_addr(O_sdram_addr), .sdram_ba(O_sdram_ba),
        .sdram_dqm(O_sdram_dqm), .sdram_dq(IO_sdram_dq),
        .memory_test(memory_test)
    );

    // LEDs: heartbeat, config read, Pico's two, program's one, processor halted
    // (test build: heartbeat, testing, a pass was right, changes each pass,
    // config read, A WORD WAS WRONG)
    reg [25:0] beat = 26'd0;
    always @(posedge clk_pixel) beat <= beat + 26'd1;
    assign leds_n = MEMORY_TEST != 0 ?
        ~{memory_test[3], config_read, memory_test[2:0], beat[25]} :
        ~{cpu_trap, cpu_leds[0], mcu_leds, config_read, beat[25]};

    wire [9:0] sym_b, sym_g, sym_r;
    // HDMI (picture and sound) or plain DVI.  It makes its own syncs; its
    // counters run three clocks behind video_timing's, from the same reset, which
    // is when the picture for each position arrives (see sim/audio_tb.cpp).
    av_out av (.clk(clk_pixel), .reset(reset), .rgb(rgb),
               .clk_audio(clk_audio), .audio_left(audio_left),
               .audio_right(audio_right), .hdmi_on(hdmi_on),
               .tmds_blue(sym_b), .tmds_green(sym_g), .tmds_red(sym_r));

    // 10:1 serialisers. The fourth "channel" is the pixel clock itself.
    wire [9:0] sym [0:3];
    assign sym[0] = sym_b;
    assign sym[1] = sym_g;
    assign sym[2] = sym_r;
    assign sym[3] = 10'b0000011111;

    wire [3:0] serial;
    genvar i;
    generate
        for (i = 0; i < 4; i = i + 1) begin : ser
            OSER10 oser (
                .Q(serial[i]),
                .D0(sym[i][0]), .D1(sym[i][1]), .D2(sym[i][2]), .D3(sym[i][3]),
                .D4(sym[i][4]), .D5(sym[i][5]), .D6(sym[i][6]), .D7(sym[i][7]),
                .D8(sym[i][8]), .D9(sym[i][9]),
                .PCLK(clk_pixel), .FCLK(clk_x5), .RESET(reset)
            );
        end
    endgenerate

    ELVDS_OBUF obuf_clk (.I(serial[3]), .O(tmds_clk_p),  .OB(tmds_clk_n));
    ELVDS_OBUF obuf_b   (.I(serial[0]), .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    ELVDS_OBUF obuf_g   (.I(serial[1]), .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    ELVDS_OBUF obuf_r   (.I(serial[2]), .O(tmds_d_p[2]), .OB(tmds_d_n[2]));
endmodule
