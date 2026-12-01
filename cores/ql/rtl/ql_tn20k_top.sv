// Sinclair QL on the Tang Nano 20K: clocks, reset and the HDMI output around
// ql_core. SPDX-License-Identifier: GPL-3.0-only
// Clock settings as NanoQL v0.3.9 (pR-0000): 48 MHz = 168 / 3.5 for the QL and
// the SDRAM, 74.25 MHz = 371.25 / 5 for 1280x720.
// Selects the Gowin serialiser in hdmi/serializer.sv (as NanoQL's top did):
// this file must be the first the build reads.
`define GOWIN

module ql_tn20k_top (
    input  wire        clk_27m,
    output wire [5:0]  leds_n,

    output wire        tmds_clk_n,
    output wire        tmds_clk_p,
    output wire [2:0]  tmds_d_n,
    output wire [2:0]  tmds_d_p,

    // the system's SPI link
    input  wire        spi_sck,
    input  wire        spi_csn,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // reserved names: the 64 Mbit SDRAM in the package
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_wen_n,
    inout  wire [31:0] IO_sdram_dq,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    output wire [3:0]  O_sdram_dqm
);
    wire clk_168, lock_sys, clk;
    wire clk_hdmi_x5, lock_hdmi, clk_hdmi;

    pll_160m pll_sys (.clkout(clk_168), .lock(lock_sys), .clkin(clk_27m));
    CLKDIV div_sys (
        .CLKOUT(clk), .HCLKIN(clk_168), .RESETN(lock_sys), .CALIB(1'b0)
    );
    defparam div_sys.DIV_MODE = "3.5";
    defparam div_sys.GSREN = "false";

    pll_371m pll_hdmi (.clkout(clk_hdmi_x5), .lock(lock_hdmi), .clkin(clk_27m));
    CLKDIV div_hdmi (
        .CLKOUT(clk_hdmi), .HCLKIN(clk_hdmi_x5), .RESETN(lock_hdmi),
        .CALIB(1'b0)
    );
    defparam div_hdmi.DIV_MODE = "5";
    defparam div_hdmi.GSREN = "false";

    reg [15:0] reset_shift = 16'hffff;
    always @(posedge clk or negedge lock_sys or negedge lock_hdmi) begin
        if (!lock_sys || !lock_hdmi)
            reset_shift <= 16'hffff;
        else
            reset_shift <= {reset_shift[14:0], 1'b0};
    end
    wire reset = reset_shift[15];

    wire [23:0] rgb;
    wire video_60hz, video_reset, audio;
    wire [5:0] leds;

    ql_core core (
        .clk(clk), .clk_hdmi(clk_hdmi), .reset(reset),
        .spi_sck(spi_sck), .spi_csn(spi_csn), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .O_sdram_clk(O_sdram_clk), .O_sdram_cke(O_sdram_cke),
        .O_sdram_cs_n(O_sdram_cs_n), .O_sdram_cas_n(O_sdram_cas_n),
        .O_sdram_ras_n(O_sdram_ras_n), .O_sdram_wen_n(O_sdram_wen_n),
        .IO_sdram_dq(IO_sdram_dq), .O_sdram_addr(O_sdram_addr),
        .O_sdram_ba(O_sdram_ba), .O_sdram_dqm(O_sdram_dqm),
        .hdmi_rgb(rgb), .hdmi_60hz(video_60hz), .hdmi_reset(video_reset),
        .audio(audio), .leds(leds)
    );

    nanoql_hdmi #(.PIXEL_CLOCK(74_250_000)) hdmi_out (
        .clk_pixel_x5(clk_hdmi_x5),
        .clk_pixel(clk_hdmi),
        .reset(video_reset),
        .video_60hz(video_60hz),
        .rgb(rgb),
        .ql_audio(audio),
        .tmds_clk_n(tmds_clk_n),
        .tmds_clk_p(tmds_clk_p),
        .tmds_d_n(tmds_d_n),
        .tmds_d_p(tmds_d_p)
    );

    assign leds_n = ~leds;              // the board's LEDs are active low
endmodule
