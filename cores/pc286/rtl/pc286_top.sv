// 286 PC on the Tang Nano 20K with the FPGA Companion: clocks, reset, SDRAM controller,
// HDMI and pins around pc286_soc.
//
// Clocking, SDRAM controller and HDMI transmitter are those of tang_top.sv of
// 286-on-tang-nano20k (GPL-3.0-or-later), which that project took over from its
// author's Atari816 project.
//
// Copyright (C) 2026. GPL-3.0-or-later.
module pc286_top (
    input  wire        clk27,
    input  wire [1:0]  btn,             // [0] S1 (pin 88), [1] S2 (pin 87): high when pressed
    output wire [5:0]  leds_n,
    output wire [2:0]  tmds_p, tmds_n,
    output wire        tmds_clk_p, tmds_clk_n,
    input  wire        spi_csn, spi_sck, spi_mosi,
    output wire        spi_miso, spi_irqn,
    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,
    output wire        O_sdram_clk, O_sdram_cke, O_sdram_cs_n, O_sdram_ras_n, O_sdram_cas_n, O_sdram_wen_n,
    output wire [1:0]  O_sdram_ba,
    output wire [10:0] O_sdram_addr,
    output wire [3:0]  O_sdram_dqm,
    inout  wire [31:0] IO_sdram_dq
);
    // ── clocks ──
    wire clk_5x, clk_pix, clk_fast, clk, clk_mem, hdmi_locked, core_locked;
    rpll_hdmi pll_hdmi (.clk_in(clk27), .clk_out(clk_5x), .locked(hdmi_locked));
    rpll_core pll_core (.clk_in(clk27), .clk_out(clk_fast), .locked(core_locked));

    // Both dividers must leave reset on the same clk_fast edge, or the phase between the CPU
    // clock and the SDRAM clock is a lottery at every power-on.
    reg [1:0] clkdiv_rstn_sync = 2'b00;
    always @(posedge clk_fast or negedge core_locked)
        if (!core_locked) clkdiv_rstn_sync <= 2'b00;
        else              clkdiv_rstn_sync <= {clkdiv_rstn_sync[0], 1'b1};
    CLKDIV #(.DIV_MODE("4"), .GSREN("false")) clkdiv_cpu (.CLKOUT(clk),     .HCLKIN(clk_fast), .RESETN(clkdiv_rstn_sync[1]), .CALIB(1'b1));
    CLKDIV #(.DIV_MODE("2"), .GSREN("false")) clkdiv_mem (.CLKOUT(clk_mem), .HCLKIN(clk_fast), .RESETN(clkdiv_rstn_sync[1]), .CALIB(1'b1));

    // ── power-on reset: 1.2 ms after the core is loaded and the PLL has locked. The
    //    buttons do not reset anything: the companion has them (S1 menu, S2 restart) ──
    reg [15:0] rst_timer = 16'd0;
    wire timer_done = rst_timer[15];
    always @(posedge clk27)
        if (!timer_done) rst_timer <= rst_timer + 16'd1;
    wire hw_reset_n = timer_done && core_locked;
    wire hdmi_rst_n = hw_reset_n && hdmi_locked;
    CLKDIV #(.DIV_MODE("5"), .GSREN("false")) clkdiv_hdmi (.CLKOUT(clk_pix), .HCLKIN(clk_5x), .RESETN(hdmi_rst_n), .CALIB(1'b1));

    reg [2:0] por_s = 3'b111;
    always @(posedge clk) por_s <= {por_s[1:0], !hw_reset_n};
    wire por = por_s[2];

    // ── the machine ──
    wire [9:0]   cx, cy;
    wire [23:0]  rgb;
    wire         hsync, vsync;
    wire [15:0]  audio;
    wire [5:0]   leds;
    wire         sdram_ready;
    wire         ram_req, ram_read, ram_write, ram_burst, ram_complete, ram_refresh;
    wire [255:0] ram_brdata;
    wire [22:0]  ram_addr;
    wire [31:0]  ram_wdata, ram_rdata;
    wire [3:0]   ram_wmask;

    reg [1:0] ready_s;
    always @(posedge clk) ready_s <= {ready_s[0], sdram_ready};

    pc286_soc #(.CLK_HZ(24_300_000)) soc (
        .clk(clk), .clk_pix(clk_pix), .por(por), .mem_ready(ready_s[1]),
        .buttons({btn[0], btn[1]}), .leds(leds),
        .cx(cx), .cy(cy), .rgb(rgb), .hsync(hsync), .vsync(vsync), .audio(audio),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .ram_req(ram_req), .ram_read(ram_read), .ram_write(ram_write), .ram_burst(ram_burst),
        .ram_addr(ram_addr), .ram_wdata(ram_wdata), .ram_wmask(ram_wmask), .ram_rdata(ram_rdata),
        .ram_brdata(ram_brdata[127:0]), .ram_complete(ram_complete), .ram_refresh(ram_refresh),
        .dbg_char_valid(), .dbg_char());
    assign leds_n = ~leds;

    gw2ar_sdram #(.FREQ(48_600_000)) sdram (
        .clk(clk), .clk_mem(clk_mem), .reset_n(hw_reset_n),
        .req(ram_req), .req_complete(ram_complete), .read_en(ram_read), .write_en(ram_write),
        .burst(ram_burst), .burst_long(1'b1), .addr({2'b00, ram_addr}), .rdata(ram_rdata), .burst_rdata(ram_brdata),
        .wdata(ram_wdata), .wmask(ram_wmask), .refresh(ram_refresh),
        .O_sdram_clk(O_sdram_clk), .O_sdram_cke(O_sdram_cke), .O_sdram_cs_n(O_sdram_cs_n),
        .O_sdram_ras_n(O_sdram_ras_n), .O_sdram_cas_n(O_sdram_cas_n), .O_sdram_wen_n(O_sdram_wen_n),
        .O_sdram_ba(O_sdram_ba), .O_sdram_addr(O_sdram_addr), .O_sdram_dqm(O_sdram_dqm),
        .IO_sdram_dq(IO_sdram_dq), .sdram_ready(sdram_ready));

    // ── HDMI: 640x480 at 60 Hz with sound ──
    reg [9:0]  smp_cnt = 10'd0;         // 25.2 MHz / 525 = 48 kHz
    wire       smp_tick = smp_cnt == 10'd524;
    reg        hdmi_reset = 1'b1;
    always @(posedge clk_pix) begin
        smp_cnt <= smp_tick ? 10'd0 : smp_cnt + 10'd1;
        hdmi_reset <= !hdmi_rst_n;
    end
    wire [15:0] audio_word [1:0];
    assign audio_word[0] = audio;
    assign audio_word[1] = audio;
    wire [2:0] tmds;
    wire       tmds_clock;
    hdmi #(.VIDEO_ID_CODE(1), .DVI_OUTPUT(1'b0), .VIDEO_REFRESH_RATE(60.0), .AUDIO_RATE(48000),
           .AUDIO_BIT_WIDTH(16), .START_X(0), .START_Y(0)) hdmi_core (
        .clk_pixel_x5(clk_5x), .clk_pixel(clk_pix), .clk_audio(smp_tick),
        .reset(hdmi_reset), .serializer_reset(!hdmi_rst_n),
        .hsync_in(hsync), .vsync_in(vsync), .rgb(rgb), .audio_sample_word(audio_word),
        .tmds(tmds), .tmds_clock(tmds_clock), .cx(cx), .cy(cy),
        .frame_width(), .frame_height(), .screen_width(), .screen_height());
    TLVDS_OBUF tlvds_d0  (.I(tmds[0]),    .O(tmds_p[0]),  .OB(tmds_n[0]));
    TLVDS_OBUF tlvds_d1  (.I(tmds[1]),    .O(tmds_p[1]),  .OB(tmds_n[1]));
    TLVDS_OBUF tlvds_d2  (.I(tmds[2]),    .O(tmds_p[2]),  .OB(tmds_n[2]));
    TLVDS_OBUF tlvds_clk (.I(tmds_clock), .O(tmds_clk_p), .OB(tmds_clk_n));
endmodule
