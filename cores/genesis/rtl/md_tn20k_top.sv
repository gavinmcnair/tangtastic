// Sega Mega Drive / Genesis on the Tang Nano 20K with the FPGA Companion: board
// top level (clocks, pins, HDMI). SPDX-License-Identifier: GPL-3.0-or-later
// Clock and HDMI arrangement from Gen Thang's mdtang_top.sv and
// framebuffer_sync.sv (GPL-3.0).
module md_tn20k_top (
    input  wire        clk,              // 27 MHz crystal

    // companion SPI
    output wire        spi_miso,
    input  wire        spi_mosi,
    input  wire        spi_csn,
    input  wire        spi_sck,
    output wire        spi_irqn,

    // on-board TF card slot, 4 bit
    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // embedded SDRAM (fixed connections, not in the .cst)
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_wen_n,
    inout  wire [31:0] IO_sdram_dq,
    output wire [10:0] O_sdram_addr,
    output wire [3:0]  O_sdram_dqm,
    output wire [1:0]  O_sdram_ba,

    output wire [5:0]  leds_n,

    output wire        tmds_clk_n,
    output wire        tmds_clk_p,
    output wire [2:0]  tmds_d_n,
    output wire [2:0]  tmds_d_p
);
    // ---- clocks: 54 MHz console, its half, and the 720p screen ----------------
    wire clk_sys, clk_z80, hclk, hclk5, pll_sys_lock, pll_hdmi_lock;

    gowin_pll_sys pll_sys (
        .clkin(clk),
        .clkout(clk_sys), .clkoutp(O_sdram_clk), .clkoutd(clk_z80), .lock(pll_sys_lock)
    );
    gowin_pll_hdmi pll_hdmi (
        .clkin(clk), .clkout(hclk5), .lock(pll_hdmi_lock)
    );
    CLKDIV #(.DIV_MODE(5)) hdmi_div5 (
        .CLKOUT(hclk), .HCLKIN(hclk5), .RESETN(pll_hdmi_lock), .CALIB(1'b0)
    );

    // ---- the machine ------------------------------------------------------------
    wire [3:0]  sdram_cmd;
    wire [31:0] sdram_dq_out;
    wire        sdram_dq_oe;
    wire [10:0] cx;
    wire [9:0]  cy;
    wire [23:0] rgb;
    wire [15:0] audio_left, audio_right;
    wire [5:0]  leds;

    assign {O_sdram_cs_n, O_sdram_ras_n, O_sdram_cas_n, O_sdram_wen_n} = sdram_cmd;
    assign O_sdram_cke = 1'b1;
    assign IO_sdram_dq = sdram_dq_oe ? sdram_dq_out : 32'bz;
    assign leds_n = ~leds;

    // Gowin reads memory files relative to the source file which names them
    md_machine #(.CONFIG_FILE("../gen/config.hex")) machine (
        .clk_sys(clk_sys), .clk_z80(clk_z80), .clk_pixel(hclk),
        .locked(pll_sys_lock),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .sdram_cmd(sdram_cmd), .sdram_a(O_sdram_addr), .sdram_ba(O_sdram_ba),
        .sdram_dqm(O_sdram_dqm), .sdram_dq_out(sdram_dq_out),
        .sdram_dq_oe(sdram_dq_oe), .sdram_dq_in(IO_sdram_dq),
        .cx(cx), .cy(cy), .rgb(rgb),
        .audio_left(audio_left), .audio_right(audio_right),
        .leds(leds)
    );

    // ---- HDMI: 720p60 with 48 kHz audio -------------------------------------------
    localparam AUDIO_RATE = 48000;
    localparam AUDIO_CLK_DELAY = 74_250_000 / AUDIO_RATE / 2;
    reg [$clog2(AUDIO_CLK_DELAY)-1:0] audio_divider = 0;
    reg clk_audio = 1'b0;
    always @(posedge hclk) begin
        if (audio_divider != AUDIO_CLK_DELAY - 1)
            audio_divider <= audio_divider + 1'd1;
        else begin
            clk_audio <= ~clk_audio;
            audio_divider <= 0;
        end
    end

    logic [15:0] audio_sample_word [1:0];
    always @(posedge clk_sys) begin
        audio_sample_word[0] <= audio_left;
        audio_sample_word[1] <= audio_right;
    end

    logic [2:0] tmds;
    hdmi #(.VIDEO_ID_CODE(4),
           .VIDEO_REFRESH_RATE(60.0),
           .IT_CONTENT(1),
           .AUDIO_RATE(AUDIO_RATE),
           .AUDIO_BIT_WIDTH(16),
           .START_X(0),
           .START_Y(0))
    hdmi (.clk_pixel_x5(hclk5),
          .clk_pixel(hclk),
          .clk_audio(clk_audio),
          .rgb(rgb),
          .reset(1'b0),
          .audio_sample_word(audio_sample_word),
          .dvi_mode(1'b0),
          .interlace_mode(1'b0),
          .field(),
          .tmds(tmds),
          .tmds_clock(),
          .cx(cx),
          .cy(cy),
          .frame_width(),
          .frame_height(),
          .screen_width(),
          .screen_height());

    ELVDS_OBUF tmds_bufds [3:0] (
        .I({hclk, tmds}),
        .O({tmds_clk_p, tmds_d_p}),
        .OB({tmds_clk_n, tmds_d_n})
    );
endmodule
