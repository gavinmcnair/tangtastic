// SPDX-License-Identifier: GPL-3.0-only
// ZX81 on the Tang Nano 20K with a MiSTle FPGA Companion: pins, clocks and the
// HDMI transmitter round zx_soc.v. Only this file, plls.v and serializer.sv
// use Gowin primitives.
module zx81_top (
    input  wire        clk,            // 27 MHz crystal

    // companion (Pico) SPI, the MiSTle "M0S" pins
    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // the SDRAM inside the FPGA package; Gowin knows these names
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
    wire clk_x5, clk_pixel, clk_sys, lock_hdmi, lock_sys;
    pll_hdmi pll0 (.clkin(clk), .clkout(clk_x5), .lock(lock_hdmi));
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) clkdiv (
        .CLKOUT(clk_pixel), .HCLKIN(clk_x5), .RESETN(lock_hdmi), .CALIB(1'b0)
    );
    pll_sys pll1 (.clkin(clk), .clk_sys(clk_sys), .lock(lock_sys));

    // hold reset for about a millisecond after the PLLs lock
    wire locked = lock_hdmi & lock_sys;
    reg [16:0] por_count = 17'd0;
    reg        reset = 1'b1;
    always @(posedge clk_sys or negedge locked)
        if (!locked) begin
            por_count <= 17'd0;
            reset <= 1'b1;
        end else if (!por_count[16])
            por_count <= por_count + 17'd1;
        else
            reset <= 1'b0;

    // ---------------------------------------------------------- video, sound
    wire        hdmi_50hz;
    reg  [1:0]  preset_sync = 2'b11, rate_sync = 2'b00;
    reg         rate50 = 1'b0;
    reg  [4:0]  rate_hold = 5'd0;
    reg         pixel_reset = 1'b1;
    always @(posedge clk_pixel) begin
        preset_sync <= {preset_sync[0], reset};
        rate_sync <= {rate_sync[0], hdmi_50hz};
        // a change of rate restarts the transmitter
        if (preset_sync[1]) begin
            rate_hold <= 5'd31;
            rate50 <= 1'b0;
        end else if (rate_sync[1] != rate50) begin
            rate50 <= rate_sync[1];
            rate_hold <= 5'd31;
        end else if (rate_hold != 5'd0)
            rate_hold <= rate_hold - 5'd1;
        pixel_reset <= preset_sync[1] || rate_hold != 5'd0;
    end

    // 48 kHz from the pixel clock
    reg [26:0] audio_phase = 27'd0;
    reg        audio_toggle = 1'b0;
    // a net of its own, kept so that zx81.sdc can name the clock
    wire       clk_audio /* synthesis syn_keep=1 */;
    assign clk_audio = audio_toggle;
    always @(posedge clk_pixel)
        if (audio_phase >= 27'd74250000 - 27'd96000) begin
            audio_phase <= audio_phase - (27'd74250000 - 27'd96000);
            audio_toggle <= !audio_toggle;
        end else
            audio_phase <= audio_phase + 27'd96000;

    wire [10:0] cx, frame_width;
    wire [9:0]  cy, frame_height;
    wire [23:0] rgb;
    wire [15:0] audio_left, audio_right;
    wire [15:0] audio_word [1:0];
    assign audio_word[0] = audio_left;
    assign audio_word[1] = audio_right;

    wire [2:0] tmds;
    wire       tmds_clock;

    hdmi #(
        .VIDEO_ID_CODE(4), .VIDEO_REFRESH_RATE(60.0),
        .AUDIO_RATE(48000), .AUDIO_BIT_WIDTH(16),
        .VENDOR_NAME({"MiSTle", 16'd0}),
        .PRODUCT_DESCRIPTION({"ZX81", 96'd0})
    ) hdmi_i (
        .clk_pixel_x5(clk_x5), .clk_pixel(clk_pixel), .clk_audio(clk_audio),
        .reset(pixel_reset), .rate50(rate50), .rgb(rgb),
        .audio_sample_word(audio_word),
        .tmds(tmds), .tmds_clock(tmds_clock),
        .cx(cx), .cy(cy),
        .frame_width(frame_width), .frame_height(frame_height),
        .screen_width(), .screen_height()
    );

    ELVDS_OBUF obuf_clk (.I(tmds_clock), .O(tmds_clk_p),  .OB(tmds_clk_n));
    ELVDS_OBUF obuf_0   (.I(tmds[0]),    .O(tmds_d_p[0]), .OB(tmds_d_n[0]));
    ELVDS_OBUF obuf_1   (.I(tmds[1]),    .O(tmds_d_p[1]), .OB(tmds_d_n[1]));
    ELVDS_OBUF obuf_2   (.I(tmds[2]),    .O(tmds_d_p[2]), .OB(tmds_d_n[2]));

    // The SDRAM's clock is the inverse of the machine's (see sdram32.v). It
    // leaves through the pin's own double data rate register: an inverter in
    // the logic would also become the clock of the capture registers, outside
    // the timing analysis.
    ODDR sdram_clock (
        .Q0(O_sdram_clk), .Q1(), .D0(1'b0), .D1(1'b1), .TX(1'b0), .CLK(clk_sys)
    );

    // ---------------------------------------------------------- the core
    wire [5:0] leds;
    assign leds_n = ~leds;

    // Gowin looks for memory files from the folder of the source that reads
    // them (rtl/); the simulations, run from zx81/, use zx_soc.v's defaults
    zx_soc #(
        .CLK_HZ(52071428),
        .ROM_FILE("../gen/zx8x.hex"),
        .CONFIG_FILE("../gen/config.hex")
    ) soc (
        .clk(clk_sys), .reset(reset),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .sdram_clk(), .sdram_cke(O_sdram_cke),
        .sdram_cs_n(O_sdram_cs_n), .sdram_ras_n(O_sdram_ras_n),
        .sdram_cas_n(O_sdram_cas_n), .sdram_wen_n(O_sdram_wen_n),
        .sdram_addr(O_sdram_addr), .sdram_ba(O_sdram_ba),
        .sdram_dqm(O_sdram_dqm), .sdram_dq(IO_sdram_dq),
        .pclk(clk_pixel), .cx(cx), .cy(cy),
        .frame_width(frame_width), .frame_height(frame_height),
        .rgb(rgb), .hdmi_50hz(hdmi_50hz),
        .clk_audio(clk_audio),
        .audio_left(audio_left), .audio_right(audio_right),
        .leds(leds)
    );
endmodule
