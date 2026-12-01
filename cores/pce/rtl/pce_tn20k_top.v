// SPDX-License-Identifier: GPL-3.0-or-later
//
// PC Engine / TurboGrafx-16 (HuCard) for the Tang Nano 20K in this project's
// setup: FPGA Companion on a Raspberry Pi Pico 2 W, games mounted from the SD
// card as drive 0.
//
// Derived from PCEHeroTN RC3's rtl/pcehero_nano_top.v (terracide303), which
// wired the same console, memory and video modules. What changed here:
//   - the Pico side is companion_pce.v (NanoMig's SPI, SD card and our own
//     system control, input and loader); PCEHeroTN's SD stack is gone;
//   - the unused first SDRAM controller, the unused work RAM path into SDRAM,
//     the flash reader pins, the buttons, the DB9 port, the on board BL616
//     link and the debug instruments are gone;
//   - the ROM may span two SDRAM banks (4 MB) for Street Fighter II;
//   - a six button pad mode.
//
//   clk_sys    43.2 MHz  console, companion, loader
//   clk_ram    86.4 MHz  SDRAM controller
//   clk_pixel  28.8 MHz  video (clk_sys * 2/3), clk_pixel_x5 serialiser
`default_nettype none

module pce_tn20k_top #(
    parameter CONFIG_FILE = "config.hex"
) (
    input  wire        ex_clk_27m,

    // In-package SDRAM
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

    // HDMI
    output wire        tmds_clk_p,
    output wire        tmds_clk_n,
    output wire [2:0]  tmds_data_p,
    output wire [2:0]  tmds_data_n,

    output wire [5:0]  leds_n,        // active low

    // the Pico
    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    // microSD slot
    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    output wire        ws2812         // on-board RGB LED, held off
);
    assign ws2812 = 1'b0;

    // ------------------------------------------------------------- clocks
    wire clk_sys, clk_ram, clk_pixel, clk_pixel_x5, pll_locked;
    wire clk_ram_sdram;

    clocks_slow clocks_inst (
        .clkin_27m    (ex_clk_27m),
        .clk_sys      (clk_sys),
        .clk_ram      (clk_ram),
        .clk_pixel    (clk_pixel),
        .clk_pixel_x5 (clk_pixel_x5),
        .clk_ram_sdram(clk_ram_sdram),
        .locked       (pll_locked)
    );

    // Power-on reset: ~3 ms after configuration.
    reg [17:0] rst_cnt = 18'd0;
    always @(posedge clk_sys)
        if (!rst_cnt[17]) rst_cnt <= rst_cnt + 1'b1;
    wire sys_rst_n = rst_cnt[17];

    // ------------------------------------------------------------- the Pico
    wire        osd_toggle, osd_first;
    wire [7:0]  osd_byte;
    wire        bank2_ready;
    reg  [1:0]  mem_ready_sync = 2'b00;
    always @(posedge clk_sys) mem_ready_sync <= {mem_ready_sync[0], bank2_ready};
    wire        mem_ready = mem_ready_sync[1];

    wire [19:0] sdcw_addr;
    wire [31:0] sdcw_din;
    wire [3:0]  sdcw_dqm;
    wire        sdcw_req, sdcw_ack;

    wire        loading, loaded, load_done, rom_flip;
    wire [7:0]  rom_sz;
    wire [11:0] pad1, pad2;
    wire        cfg_reset, cfg_overscan, cfg_border, cfg_raw, cfg_scanlines;
    wire [1:0]  cfg_pad;
    wire        config_read, osd_visible;

    companion_pce #(.CONFIG_FILE(CONFIG_FILE)) companion (
        .clk(clk_sys), .reset(!sys_rst_n),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi),
        .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
        .osd_toggle(osd_toggle), .osd_first(osd_first), .osd_byte(osd_byte),
        .mem_ready(mem_ready),
        .w_addr(sdcw_addr), .w_din(sdcw_din), .w_dqm(sdcw_dqm),
        .w_req(sdcw_req), .w_ack(sdcw_ack),
        .loading(loading), .loaded(loaded), .load_done(load_done),
        .rom_sz(rom_sz), .rom_flip(rom_flip),
        .pad1(pad1), .pad2(pad2),
        .cfg_reset(cfg_reset), .cfg_pad(cfg_pad), .cfg_overscan(cfg_overscan),
        .cfg_border(cfg_border), .cfg_raw(cfg_raw),
        .cfg_scanlines(cfg_scanlines),
        .config_read(config_read), .osd_visible(osd_visible)
    );

    // ------------------------------------------------------------- reset
    // After power-on pce_reset_seq holds the cold reset until the SDRAM is up
    // and 32768 ticks (6 ms) have passed. The video chips run from then on,
    // so there is a picture (and a menu) with no game loaded.
    reg [2:0] tick_cnt = 3'd0;
    always @(posedge clk_sys) tick_cnt <= tick_cnt + 3'd1;
    wire reset_n;

    pce_reset_seq reset_seq (
        .clk_sys       (clk_sys),
        .sys_rst_n     (sys_rst_n),
        .loading       (!mem_ready),
        .clear_tick    (tick_cnt == 3'd7),
        .vram_clearing (),
        .clear_done    (),
        .vclr_cnt_out  (),
        .reset_n       (reset_n)
    );

    // The console runs when a game is in memory and the menu's reset is off.
    reg core_reset = 1'b1;
    always @(posedge clk_sys)
        core_reset <= !reset_n || loading || !loaded || cfg_reset;
    wire cold_reset = !reset_n;

    // ------------------------------------------------------------- pads
    // 0: two buttons; X and Y then double as Run and Select for pads that
    //    lack them. 1: X, Y, L, R are turbo buttons. 2: six button pad.
    wire pad_two   = cfg_pad == 2'd0;
    wire pad_turbo = cfg_pad == 2'd1;
    wire pad_six   = cfg_pad == 2'd2;

    wire [7:0] p1 = {pad1[7] | (pad_two & pad1[8]),
                     pad1[6] | (pad_two & pad1[9]), pad1[5:0]};
    wire [7:0] p2 = {pad2[7] | (pad_two & pad2[8]),
                     pad2[6] | (pad_two & pad2[9]), pad2[5:0]};

    wire [1:0] o_joy_out;
    wire [3:0] joypad_joy_in;

    joypad #(.MULTITAP(1)) joypad_inst (
        .clk         (clk_sys),
        .joy_out_sel (o_joy_out[0]),
        .joy_out_clr (o_joy_out[1]),
        .p1          (p1),
        .p2          (p2),
        .p1_turbo    (pad1[11:8]),
        .p2_turbo    (pad2[11:8]),
        .turbo_en    (pad_turbo),
        .six_en      (pad_six),
        .joy_in      (joypad_joy_in)
    );

    // ------------------------------------------------------------- console
    wire        o_rom_rd, o_rom_clken, rom_rdy;
    wire [21:0] o_rom_a;
    wire [7:0]  rom_do, rom_do_pce;
    wire [15:0] o_vram0_a, o_vram0_do, vram_dout;
    wire        o_vram0_we;
    wire [21:0] o_ext_ram_a;
    wire [7:0]  o_ext_ram_do, wram_dout;
    wire        o_ext_ram_ce, o_ext_ram_wr;
    wire signed [15:0] o_psg_sl, o_psg_sr;
    wire [1:0]  o_video_dcc;
    wire [2:0]  o_video_r, o_video_g, o_video_b;
    wire        o_video_ce, o_video_vs, o_video_hs, o_video_hbl, o_video_vbl;

    // Bit reversed US dumps are turned back on the CPU's read path.
    assign rom_do_pce = rom_flip ? {rom_do[0], rom_do[1], rom_do[2], rom_do[3],
                                    rom_do[4], rom_do[5], rom_do[6], rom_do[7]}
                                 : rom_do;

    // Work RAM and VRAM are outside pce_top (USE_INTERNAL_RAM=0). No CD, no
    // SuperGrafx, no cheats.
    pce_top #(.USE_INTERNAL_RAM(0)) pce (
        .RESET            (core_reset),
        .COLD_RESET       (cold_reset),
        .CLK              (clk_sys),
        .ROM_RD           (o_rom_rd),
        .ROM_RDY          (rom_rdy),
        .ROM_A            (o_rom_a),
        .ROM_DO           (rom_do_pce),
        .ROM_SZ           (rom_sz),
        .ROM_POP          (1'b0),
        .ROM_CLKEN        (o_rom_clken),
        .BRM_A            (),
        .BRM_DI           (),
        .BRM_DO           (8'd0),
        .BRM_WE           (),
        .VRAM0_A          (o_vram0_a),
        .VRAM0_DO         (o_vram0_do),
        .VRAM0_RD         (),
        .VRAM0_WE         (o_vram0_we),
        .VRAM0_DI         (vram_dout),
        .VRAM1_A          (),
        .VRAM1_DO         (),
        .VRAM1_RD         (),
        .VRAM1_WE         (),
        .VRAM1_DI         (16'd0),
        .GG_EN            (1'b0),
        .GG_CODE          (129'd0),
        .GG_RESET         (1'b0),
        .GG_AVAIL         (),
        .SP64             (1'b0),
        .SGX              (1'b0),
        .JOY_OUT          (o_joy_out),
        .JOY_IN           (joypad_joy_in),
        .CD_EN            (1'b0),
        .EXT_RAM_A        (o_ext_ram_a),
        .EXT_RAM_DO       (o_ext_ram_do),
        .EXT_RAM_DI       (wram_dout),
        .EXT_RAM_CE       (o_ext_ram_ce),
        .EXT_RAM_RD       (),
        .EXT_RAM_WR       (o_ext_ram_wr),
        .EXT_RAM_CPU_CE   (),
        .AC_EN            (1'b0),
        .ADRAM_A          (),
        .ADRAM_DI         (),
        .ADRAM_DO         (4'd0),
        .ADRAM_WE         (),
        .ADRAM_RD         (),
        .CD_STAT          (8'd0),
        .CD_MSG           (8'd0),
        .CD_STAT_GET      (1'b0),
        .CD_COMM          (),
        .CD_COMM_SEND     (),
        .CD_DOUT_REQ      (1'b0),
        .CD_DOUT          (),
        .CD_DOUT_SEND     (),
        .CD_REGION        (1'b0),
        .CD_RESET         (),
        .CD_DATA          (8'd0),
        .CD_WR            (1'b0),
        .CD_DATA_END      (),
        .CD_DM            (1'b0),
        .CD_FIFO_HALFFULL (),
        .CDDA_SL          (),
        .CDDA_SR          (),
        .ADPCM_S          (),
        .PSG_SL           (o_psg_sl),
        .PSG_SR           (o_psg_sr),
        .BG_EN            (1'b1),
        .SPR_EN           (1'b1),
        .GRID_EN          (2'd0),
        .CPU_PAUSE_EN     (1'b0),
        .BORDER_EN        (!cfg_border),
        .ReducedVBL       (cfg_overscan),
        .VIDEO_DCC        (o_video_dcc),
        .VIDEO_R          (o_video_r),
        .VIDEO_G          (o_video_g),
        .VIDEO_B          (o_video_b),
        .VIDEO_BW         (),
        .VIDEO_CE         (o_video_ce),
        .VIDEO_CE_FS      (),
        .VIDEO_VS         (o_video_vs),
        .VIDEO_HS         (o_video_hs),
        .VIDEO_HBL        (o_video_hbl),
        .VIDEO_VBL        (o_video_vbl),
        .DBG_VDC_AR       (),
        .DBG_VDC_WDATA    (),
        .DBG_VDC_WSTB     (),
        .DBG_VDC_ARMAX    (),
        .DBG_VDC_INITDONE (),
        .DBG_CPU_WR       ()
    );

    vram_bram vram0 (
        .clk  (clk_sys),
        .addr (o_vram0_a[14:0]),
        .din  (o_vram0_do),
        .we   (o_vram0_we),
        .dout (vram_dout)
    );

    wram_bram wram0 (
        .clk  (clk_sys),
        .addr (o_ext_ram_a[12:0]),
        .din  (o_ext_ram_do),
        .we   (o_ext_ram_ce & o_ext_ram_wr),
        .dout (wram_dout)
    );

    // ------------------------------------------------------------- ROM
    wire [22:0] ldr_ram_addr;
    wire [7:0]  ldr_ram_din;
    wire [15:0] ldr_ram_din16;
    wire        ldr_ram_req, ldr_ram_write, ldr_ram_wword;
    wire [7:0]  rom_b2_dout;
    wire [31:0] rom_b2_dout_w, rom_b2_dout_w2;
    wire        rom_b2_busy;

    // The ROM comes from the SD card only (SKIP_FLASH_COPY): the flash pins
    // are not connected, so the board's flash is never touched.
    rom_loader #(.WORD_WRITE(0), .SKIP_FLASH_COPY(1)) rom_cache (
        .clk        (clk_sys),
        .rstn       (sys_rst_n),
        .mem_ready  (bank2_ready),
        .ram_dout_w (rom_b2_dout_w),
        .ram_dout_w2(rom_b2_dout_w2),
        .mspi_sclk  (),
        .mspi_cs    (),
        .mspi_mosi  (),
        .mspi_miso  (1'b0),
        .ram_addr   (ldr_ram_addr),
        .ram_din    (ldr_ram_din),
        .ram_din16  (ldr_ram_din16),
        .ram_wword  (ldr_ram_wword),
        .ram_req    (ldr_ram_req),
        .ram_write  (ldr_ram_write),
        .ram_dout   (rom_b2_dout),
        .ram_busy   (rom_b2_busy),
        .cache_invalidate(loading | load_done),
        .rom_a      (o_rom_a),
        .rom_rd     (o_rom_rd),
        .rom_clken  (o_rom_clken),
        .rom_do     (rom_do),
        .rom_hit    (),
        .rom_rdy    (rom_rdy),
        .loading    (),
        .rom_ok     (),
        .sdram_ok   ()
    );

    wire [19:0] rom_b2_addr;
    wire [31:0] rom_b2_din, rom_b2_dout32, rom_b2_dout32_2;
    wire [3:0]  rom_b2_dqm;
    wire        rom_b2_req, rom_b2_we, rom_b2_ack;

    pce_sdram_bank2_client #(.ENABLE_CACHE(0), .WIDE_LINE(1)) rom_client (
        .clk        (clk_sys),
        .rstn       (sys_rst_n),
        .ram_din16  (ldr_ram_din16),
        .ram_wword  (ldr_ram_wword),
        .ram_din    (ldr_ram_din),
        .ram_req    (ldr_ram_req),
        .ram_write  (ldr_ram_write),
        .ram_addr   (ldr_ram_addr),
        .ram_dout   (rom_b2_dout),
        .ram_dout_w (rom_b2_dout_w),
        .ram_dout_w2(rom_b2_dout_w2),
        .ram_busy   (rom_b2_busy),
        .b2_addr    (rom_b2_addr),
        .b2_din     (rom_b2_din),
        .b2_dout    (rom_b2_dout32),
        .b2_dout2   (rom_b2_dout32_2),
        .b2_dqm     (rom_b2_dqm),
        .b2_req     (rom_b2_req),
        .b2_we      (rom_b2_we),
        .b2_ack     (rom_b2_ack)
    );

    // ------------------------------------------------------------- SDRAM
    // Bank 0 and bank 1 hold the ROM. The controller's second client port is
    // unused; it only keeps bank 1 refreshed.
    pce_sdram_bank2 #(
        .RAM_CLOCK_SPEED(86_400_000)
    ) bank2 (
        .clk      (clk_ram),
        .reset_n  (sys_rst_n),
        .ready    (bank2_ready),

        .rom_addr (rom_b2_addr), .rom_din (rom_b2_din), .rom_dout (rom_b2_dout32),
        .rom_dout2(rom_b2_dout32_2),
        .rom_dqm  (rom_b2_dqm),  .rom_req (rom_b2_req), .rom_we  (rom_b2_we),
        .rom_ack  (rom_b2_ack),

        .sdcw_addr(sdcw_addr), .sdcw_din(sdcw_din), .sdcw_dqm(sdcw_dqm),
        .sdcw_req (sdcw_req),  .sdcw_ack(sdcw_ack),

        .wram_addr(19'd0), .wram_din(32'd0), .wram_dout(),
        .wram_dqm (4'hF),  .wram_req(1'b0),  .wram_we (1'b0), .wram_ack(),

        .sd_data (IO_sdram_dq),
        .sd_addr (O_sdram_addr),
        .sd_dqm  (O_sdram_dqm),
        .sd_ba   (O_sdram_ba),
        .sd_cke  (O_sdram_cke),
        .sd_cs   (O_sdram_cs_n),
        .sd_we   (O_sdram_wen_n),
        .sd_ras  (O_sdram_ras_n),
        .sd_cas  (O_sdram_cas_n),

        .dbg_sd_cmd(), .dbg_ras1_port(), .dbg_cas1_port(),
        .dbg_bankbusy0(), .dbg_bankbusy1(),
        .dbg_need_refresh_rom(), .dbg_need_refresh_wram(),
        .dbg_force_refresh_rom(), .dbg_force_refresh_wram(),
        .dbg_refresh_addr_rom(), .dbg_refresh_addr_wram(),
        .dbg_bank_row0(), .dbg_bank_row1(),
        .dbg_bank_rfsh0(), .dbg_bank_rfsh1(),
        .dbg_sd_data_q(), .dbg_latch2_port(), .dbg_latch2_addr(),
        .dbg_write_recent()
    );
    // The chip's clock: clk_ram inverted, made by the pin's output DDR cell as
    // MiSTer's controller does it (D0 goes out while clk_ram is high, D1 while it
    // is low). Its rising edge is half a cycle after the edge that launches
    // address, command and data, and it leaves the FPGA through the same kind of
    // cell as they do, so their delays cancel. The PLL's shifted output is no
    // longer used. See pce.sdc for the timing.
    ODDR sdram_clk_oddr (
        .Q0 (O_sdram_clk),
        .Q1 (),
        .D0 (1'b0),
        .D1 (1'b1),
        .TX (1'b0),
        .CLK(clk_ram)
    );

    // ------------------------------------------------------------- video
    wire [23:0] sd_rgb;
    wire        sd_de, sd_hsync, sd_vsync;

    // menu settings on the pixel clock
    reg [1:0] scan_sync = 2'b00, raw_sync = 2'b00, idle_sync = 2'b11;
    always @(posedge clk_pixel) begin
        scan_sync <= {scan_sync[0], cfg_scanlines};
        raw_sync  <= {raw_sync[0], cfg_raw};
        idle_sync <= {idle_sync[0], loading || !loaded};
    end
    wire crt_en    = scan_sync[1];
    wire idle_bars = idle_sync[1];

    // The picture fills 640 of the 720 pixel active width (a 4:3 picture).
    pce_scandoubler #(
        .H_CONT_START (135),
        .H_CONT_W     (640)
    ) scandoubler (
        .clk_sys   (clk_sys),
        .ce        (o_video_ce),
        .r         (o_video_r),
        .g         (o_video_g),
        .b         (o_video_b),
        .hs        (o_video_hs),
        .vs        (o_video_vs),
        .hbl       (o_video_hbl),
        .vbl       (o_video_vbl),
        .dcc       (o_video_dcc),
        .clk_pixel (clk_pixel),
        .rgb       (sd_rgb),
        .de        (sd_de),
        .hsync     (sd_hsync),
        .vsync     (sd_vsync),
        .crt_en    (crt_en)
    );

    // With no game loaded, or one on its way: 8 colour bars, 90 pixels each.
    reg [9:0] idle_hx = 10'd0;
    always @(posedge clk_pixel) idle_hx <= sd_de ? idle_hx + 10'd1 : 10'd0;
    reg [2:0] idle_bar;
    always @* begin
        if      (idle_hx < 10'd90)  idle_bar = 3'd0;
        else if (idle_hx < 10'd180) idle_bar = 3'd1;
        else if (idle_hx < 10'd270) idle_bar = 3'd2;
        else if (idle_hx < 10'd360) idle_bar = 3'd3;
        else if (idle_hx < 10'd450) idle_bar = 3'd4;
        else if (idle_hx < 10'd540) idle_bar = 3'd5;
        else if (idle_hx < 10'd630) idle_bar = 3'd6;
        else                        idle_bar = 3'd7;
    end
    wire [7:0] idle_r = (idle_bar == 3'd0 || idle_bar == 3'd1 ||
                         idle_bar == 3'd4 || idle_bar == 3'd5) ? 8'hC0 : 8'h00;
    wire [7:0] idle_g = (idle_bar <= 3'd3) ? 8'hC0 : 8'h00;
    wire [7:0] idle_b = (idle_bar[0] == 1'b0 && idle_bar != 3'd7) ? 8'hC0 : 8'h00;

    wire [23:0] pal_rgb;
    pce_colour_pal colour_pal (
        .grb ({sd_rgb[15:13], sd_rgb[23:21], sd_rgb[7:5]}),
        .q   (pal_rgb)
    );
    // CRT-Lite blends levels, so the palette is bypassed with it.
    wire        colours_orig = !raw_sync[1] && !crt_en;
    wire [23:0] col_rgb = colours_orig ? pal_rgb : sd_rgb;
    wire [23:0] pic_rgb = idle_bars ? {idle_r, idle_g, idle_b} : col_rgb;

    // The menu's bytes, from clk_sys: follow the toggle (the bytes are 400 ns
    // apart, about 11 pixel clocks).
    reg [2:0] osd_sync = 3'b000;
    always @(posedge clk_pixel) osd_sync <= {osd_sync[1:0], osd_toggle};
    reg       osd_strobe_p = 1'b0, osd_first_p = 1'b0;
    reg [7:0] osd_byte_p = 8'd0;
    always @(posedge clk_pixel) begin
        osd_strobe_p <= osd_sync[2] != osd_sync[1];
        if (osd_sync[2] != osd_sync[1]) begin
            osd_first_p <= osd_first;
            osd_byte_p <= osd_byte;
        end
    end

    wire [5:0] osd_r6, osd_g6, osd_b6;
    osd_u8g2 osd_inst (
        .clk   (clk_pixel),
        .reset (!pll_locked),
        .data_in_strobe (osd_strobe_p),
        .data_in_start  (osd_first_p),
        .data_in        (osd_byte_p),
        .hs (sd_hsync),
        .vs (sd_vsync),
        .x_offset (-12'sd64),
        .y_offset (10'sd15),
        .r_in (pic_rgb[23:18]),
        .g_in (pic_rgb[15:10]),
        .b_in (pic_rgb[7:2]),
        .r_out (osd_r6),
        .g_out (osd_g6),
        .b_out (osd_b6)
    );
    wire [23:0] osd_rgb = {osd_r6, osd_r6[5:4], osd_g6, osd_g6[5:4],
                           osd_b6, osd_b6[5:4]};

    // ------------------------------------------------------------- audio
    // A phase accumulator on clk_pixel makes clk_audio, averaging 48 kHz:
    // AUD_INC = 48000 * 2^25 / 28.8 MHz. The PSG output (clk_sys) is sampled
    // on each tick without a synchroniser; at worst one sample is noisy.
    localparam [24:0] AUD_INC = 25'd55924;
    reg [24:0] aud_acc    = 25'd0;
    reg        clk_audio  = 1'b0;
    reg        aud_tick   = 1'b0;
    reg [15:0] aud_word_l = 16'h0000;
    reg [15:0] aud_word_r = 16'h0000;
    always @(posedge clk_pixel) begin
        aud_acc   <= aud_acc + AUD_INC;
        clk_audio <= aud_acc[24];
        aud_tick  <= (clk_audio != aud_acc[24]);
        if (aud_tick) begin
            aud_word_l <= idle_bars ? 16'd0 : o_psg_sl;
            aud_word_r <= idle_bars ? 16'd0 : o_psg_sr;
        end
    end

    // ------------------------------------------------------------- HDMI
    wire [2:0]  di_mode;
    wire [23:0] di_video;
    wire [5:0]  di_control;
    wire [11:0] di_island;

    pce_hdmi_di #(
        .LINE(910), .H_ACT_LO(95), .H_ACT_HI(815),
        .V_ACT_START(38), .V_ACT_LINES(480),
        .DI_PACKETS(1),
        .DI_ENABLE(1),
        .VIDEO_RATE(28_800_000.0), .AUDIO_RATE(48_000), .AUDIO_BIT_WIDTH(16),
        .VIDEO_ID_CODE(2)
    ) hdmi_di (
        .clk_pixel   (clk_pixel),
        .clk_audio   (clk_audio),
        .reset       (1'b0),
        .rgb         (osd_rgb),
        .de          (sd_de),
        .hsync       (sd_hsync),
        .vsync       (sd_vsync),
        .audio_word_l(aud_word_l),
        .audio_word_r(aud_word_r),
        .aspect_16_9 (1'b0),
        .tmds_mode        (di_mode),
        .tmds_video_data  (di_video),
        .tmds_control_data(di_control),
        .tmds_island_data (di_island),
        .dbg_hb0_acr_seen  (),
        .dbg_hb0_audio_seen()
    );

    wire [9:0] tmds_internal [2:0];
    tmds_channel #(.CN(0)) tmds0 (
        .clk_pixel(clk_pixel), .video_data(di_video[7:0]),
        .data_island_data(di_island[3:0]), .control_data(di_control[1:0]),
        .mode(di_mode), .tmds(tmds_internal[0])
    );
    tmds_channel #(.CN(1)) tmds1 (
        .clk_pixel(clk_pixel), .video_data(di_video[15:8]),
        .data_island_data(di_island[7:4]), .control_data(di_control[3:2]),
        .mode(di_mode), .tmds(tmds_internal[1])
    );
    tmds_channel #(.CN(2)) tmds2 (
        .clk_pixel(clk_pixel), .video_data(di_video[23:16]),
        .data_island_data(di_island[11:8]), .control_data(di_control[5:4]),
        .mode(di_mode), .tmds(tmds_internal[2])
    );

    // Serialiser reset at power-up, synchronised into clk_pixel_x5 (as
    // upstream; the path to the serialisers' RESET is excepted in pce.sdc).
    reg [7:0] vrst_cnt = 8'd0;
    always @(posedge clk_pixel)
        if (!vrst_cnt[7]) vrst_cnt <= vrst_cnt + 1'b1;

    (* syn_preserve = 1 *) reg vrst_sync1 = 1'b0;
    (* syn_preserve = 1 *) reg vrst_sync2 = 1'b0;
    always @(posedge clk_pixel_x5) begin
        vrst_sync1 <= vrst_cnt[7];
        vrst_sync2 <= vrst_sync1;
    end
    wire ser_reset = !vrst_sync2;

    wire [2:0] tmds;
    serializer #(.NUM_CHANNELS(3), .VIDEO_RATE(0)) serializer_inst (
        .clk_pixel     (clk_pixel),
        .clk_pixel_x5  (clk_pixel_x5),
        .reset         (ser_reset),
        .tmds_internal (tmds_internal),
        .tmds          (tmds),
        .tmds_clock    ()
    );

    ELVDS_OBUF tmds_bufds [3:0] (
        .I  ({clk_pixel, tmds}),
        .O  ({tmds_clk_p, tmds_data_p}),
        .OB ({tmds_clk_n, tmds_data_n})
    );

    // ------------------------------------------------------------- LEDs
    // 0: a game is loaded   1: loading   2: the Pico has read the menu
    // 3: the menu is showing   4: held in reset   5: heartbeat
    reg [24:0] heartbeat = 25'd0;
    always @(posedge clk_sys) heartbeat <= heartbeat + 1'b1;
    assign leds_n = ~{heartbeat[24], core_reset, osd_visible, config_read,
                      loading, loaded};
endmodule
`default_nettype wire
