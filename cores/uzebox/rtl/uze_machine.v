// The whole core without clocks and pins: the Uzebox (UzeTang, patched), the
// Companion side, the game / card / EEPROM engine and the on screen menu.
// Written for this project.
// SPDX-License-Identifier: GPL-3.0-or-later
module uze_machine #(
    parameter CONFIG_FILE = "config.hex",
    parameter SD_SIMULATE = 0,
    parameter SETTLE_BITS = 16,
    parameter FLUSH_BITS  = 25,
    parameter SELECT_CYCLES = 26'd43_000_000   // 1.5 s
) (
    input  wire        clk,            // AVR, SDRAM and Companion: 28.6875 MHz
    input  wire        reset,          // power on (clk)
    input  wire        clk_pix,        // 27 MHz
    input  wire        clk_pix5,
    input  wire        rst_pix,

    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    output wire        sdram_cke,
    output wire        sdram_cs_n,
    output wire        sdram_ras_n,
    output wire        sdram_cas_n,
    output wire        sdram_we_n,
    output wire [10:0] sdram_addr,
    output wire [1:0]  sdram_ba,
    output wire [3:0]  sdram_dqm,
    output wire [31:0] sdram_dq_out,
    output wire        sdram_dq_oe,
    input  wire [31:0] sdram_dq_in,

    output wire [2:0]  tmds,
    output wire        tmds_clock,

    output wire [5:0]  leds
);
    // the watchdog's random seed, as UzeTang's top level
    reg [31:0] lfsr = 32'h1;
    always @(posedge clk) lfsr <= {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};
    wire avr_reset;
    reg [31:0] wd_seed;
    always @(posedge clk) if (avr_reset) wd_seed <= lfsr;

    // ---------------- Companion ----------------
    wire [1:0]  rstart, wstart;
    wire [31:0] rsector;
    wire        rbusy, rdone, outen;
    wire [8:0]  outaddr;
    wire [7:0]  outbyte, inbyte;
    wire [7:0]  mounted;
    wire [63:0] image_size;
    wire        osd_strobe, mcu_start, osd_opened;
    wire [7:0]  mcu_data;
    wire [11:0] pad1, pad2;
    wire        pad2_seen;
    wire        cfg_reset, cfg_selector;
    wire [1:0]  cfg_volume;
    wire        config_read;
    wire [1:0]  sys_leds;

    companion_uze #(.CONFIG_FILE(CONFIG_FILE), .SD_SIMULATE(SD_SIMULATE)) companion (
        .clk(clk), .reset(reset),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .sd_rstart(rstart), .sd_wstart(wstart), .sd_rsector(rsector),
        .sd_rbusy(rbusy), .sd_rdone(rdone), .sd_outen(outen),
        .sd_outaddr(outaddr), .sd_outbyte(outbyte), .sd_inbyte(inbyte),
        .sd_image_mounted(mounted), .sd_image_size(image_size),
        .osd_strobe(osd_strobe), .mcu_start(mcu_start), .mcu_data(mcu_data),
        .osd_opened(osd_opened),
        .pad1(pad1), .pad2(pad2), .pad2_seen(pad2_seen),
        .cfg_reset(cfg_reset), .cfg_selector(cfg_selector), .cfg_volume(cfg_volume),
        .config_read(config_read), .leds(sys_leds)
    );

    // ---------------- game, card and EEPROM ----------------
    wire        ld_we;
    wire [14:0] ld_addr;
    wire [15:0] ld_data;
    wire [10:0] ee_addr;
    wire        ee_we, ee_dirtied;
    wire [7:0]  ee_wdata, ee_rdata;
    wire        media_hold, boot_loader;
    wire        card_present;
    wire [31:0] card_blocks;
    wire        card_rd, card_wr, card_abort, card_done;
    wire [31:0] card_lba;
    wire [8:0]  buf_addr;
    wire        buf_we;
    wire [7:0]  buf_wdata, buf_q;
    wire        media_busy, game_loaded, save_present;

    uze_media #(.SETTLE_BITS(SETTLE_BITS), .FLUSH_BITS(FLUSH_BITS)) media (
        .clk(clk), .reset(reset),
        .image_mounted(mounted), .image_size(image_size),
        .sd_rstart(rstart), .sd_wstart(wstart), .sd_rsector(rsector),
        .sd_rbusy(rbusy), .sd_rdone(rdone), .sd_outen(outen),
        .sd_outaddr(outaddr), .sd_outbyte(outbyte), .sd_inbyte(inbyte),
        .ld_we(ld_we), .ld_addr(ld_addr), .ld_data(ld_data),
        .ee_addr(ee_addr), .ee_we(ee_we), .ee_wdata(ee_wdata), .ee_rdata(ee_rdata),
        .ee_dirtied(ee_dirtied), .flush_now(osd_opened),
        .hold(media_hold), .boot_loader(boot_loader),
        .card_present(card_present), .card_blocks(card_blocks),
        .card_rd(card_rd), .card_wr(card_wr), .card_lba(card_lba),
        .card_abort(card_abort), .card_done(card_done),
        .buf_addr(buf_addr), .buf_we(buf_we), .buf_wdata(buf_wdata), .buf_q(buf_q),
        .busy_led(media_busy), .game_loaded(game_loaded),
        .save_present_o(save_present)
    );

    wire       sd_cs_n, sd_xfer;
    wire [7:0] sd_tx, sd_rx;

    uze_sdcard card (
        .clk(clk), .reset(avr_reset),
        .present(card_present), .blocks(card_blocks),
        .cs_n(sd_cs_n), .xfer(sd_xfer), .tx(sd_tx), .rx(sd_rx),
        .req_rd(card_rd), .req_wr(card_wr), .req_lba(card_lba),
        .req_abort(card_abort), .done(card_done),
        .buf_addr(buf_addr), .buf_we(buf_we), .buf_wdata(buf_wdata), .buf_q(buf_q)
    );

    // "Card game list": Bootloader5 shows its list when a button is held
    // while the console starts
    reg [25:0] select_cnt = 26'd0;
    reg        select_hold = 1'b0;
    always @(posedge clk) begin
        if (avr_reset)
            select_cnt <= cfg_selector ? SELECT_CYCLES : 26'd0;
        else if (select_cnt != 26'd0)
            select_cnt <= select_cnt - 26'd1;
        select_hold <= select_cnt != 26'd0;
    end

    // ---------------- the console ----------------
    wire        led_sd, led_ram, video_locked;
    wire [9:0]  cx, cy;
    wire [23:0] rgb_core, rgb_final;

    uzebox_system #(.SPIRAM_BITS(23), .SDRAM_FREQ(28_687_500)) sys (
        .clk(clk), .clk_pix(clk_pix), .clk_pix5(clk_pix5),
        .rst(reset), .avr_hold(cfg_reset | media_hold),
        .rst_vec(boot_loader ? 16'h7800 : 16'h0000),
        .rst_pix(rst_pix), .lock_en(1'b1), .wd_seed(wd_seed),
        .ld_we(ld_we), .ld_addr(ld_addr), .ld_data(ld_data),
        .pad1_buttons({4'd0, pad1 | {11'd0, select_hold}}), .pad1_connected(1'b1),
        .pad2_buttons({4'd0, pad2}), .pad2_connected(pad2_seen),
        .ee_ext_we(ee_we), .ee_ext_addr(ee_addr), .ee_ext_wdata(ee_wdata),
        .ee_ext_rdata(ee_rdata), .ee_dirtied(ee_dirtied),
        .sd_cs_n(sd_cs_n), .sd_xfer(sd_xfer), .sd_tx(sd_tx), .sd_rx(sd_rx),
        .avr_reset(avr_reset),
        .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n), .sdram_ras_n(sdram_ras_n),
        .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n), .sdram_addr(sdram_addr),
        .sdram_ba(sdram_ba), .sdram_dqm(sdram_dqm),
        .sdram_dq_out(sdram_dq_out), .sdram_dq_oe(sdram_dq_oe),
        .sdram_dq_in(sdram_dq_in),
        .tmds(tmds), .tmds_clock(tmds_clock),
        .cx(cx), .cy(cy), .rgb_core(rgb_core), .rgb_final(rgb_final),
        .volume(cfg_volume),
        .uart_tx(), .uart_rx(1'b1), .esp_rst_n(),
        .led_sd(led_sd), .led_ram(led_ram), .video_locked(video_locked), .waiting(),
        .dbg_istart(), .dbg_pc(), .cpu_ce()
    );

    uze_osd osd (
        .clk(clk), .reset(reset),
        .data_in_strobe(osd_strobe), .data_in_start(mcu_start), .data_in(mcu_data),
        .clk_pixel(clk_pix), .cx(cx), .cy(cy),
        .rgb_in(rgb_core), .rgb_out(rgb_final)
    );

    reg [23:0] beat = 24'd0;
    always @(posedge clk) beat <= beat + 24'd1;
    assign leds = {save_present, led_ram, led_sd, media_busy,
                   config_read, video_locked ? beat[23] : beat[20]};
endmodule
