// Game Boy / Game Boy Color for the Tang Nano 20K with a MiSTle FPGA Companion:
// everything except the PLLs, the HDMI encoder and the output pins, so that the
// same module is simulated and built.
//
// The machine is the MiSTer Game Boy core in the form open-pocket-gbc adapted
// it to this chip (vendor/opgbc, GPL-3.0), with that project's SDRAM
// controller, framebuffer and clock enables. Its menu processor is replaced by
// the companion link (MiSTle's mcu_spi and sd_card) and gb_loader.
//
// Clocks: clk_sys 33.75 MHz (the Game Boy runs at clk_sys / 8, 0.6 % fast),
// clk_pixel 74.25 MHz (or 27 MHz for 480p).
//
// SDRAM (8 MB): 0x000000 cartridge ROM (up to 7.5 MB), 0x780000 cartridge RAM,
// 0x7C0000 three framebuffers.
module gb_soc #(
    parameter P480 = 0,
    parameter CONFIG_FILE = "config.hex",
    parameter TEXT_FILE = "text.hex",
    parameter SIMULATE = 0,                 // shorter SD card start-up
    parameter [31:0] AUTOSAVE_QUIET = 32'd67500000,
    parameter [31:0] AUTOSAVE_MAX   = 32'd1012500000,
    parameter [31:0] REQUEST_TMO    = 32'd168750000,
    parameter [31:0] SD_SETTLE      = 32'd67500,
    parameter [31:0] COMBO_CYCLES   = 32'd33750000,
    parameter [31:0] CRAM_CLEAR     = 32'h00020000
) (
    input  wire        clk_sys,
    input  wire        clk_sys_p,       // clk_sys shifted 180 degrees, SDRAM
    input  wire        locked_sys,
    input  wire        clk_pixel,
    input  wire        locked_pixel,

    input  wire [1:0]  buttons,         // S1, S2 (high = pressed)
    output wire [5:0]  leds,            // high = lit

    // companion SPI
    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    // SD card
    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // SDRAM
    output wire        O_sdram_clk,
    output wire        O_sdram_cke,
    output wire        O_sdram_cs_n,
    output wire        O_sdram_cas_n,
    output wire        O_sdram_ras_n,
    output wire        O_sdram_wen_n,
    output wire [3:0]  O_sdram_dqm,
    output wire [10:0] O_sdram_addr,
    output wire [1:0]  O_sdram_ba,
    inout  wire [31:0] IO_sdram_dq,

    // video and audio for the HDMI encoder (pixel clock domain)
    input  wire [10:0] cx,
    input  wire [9:0]  cy,
    output wire [23:0] rgb,
    output reg         clk_audio,
    output reg  [15:0] audio_l,
    output reg  [15:0] audio_r
);
    localparam [20:0] FB_BASE_W = 21'h1F0000;        // byte 0x7C0000
    localparam [22:0] CRAM_BASE = 23'h780000;

    // ------------------------------------------------------------ resets
    reg [7:0] por_cnt = 8'd0;
    reg       sys_rst = 1'b1;
    always @(posedge clk_sys or negedge locked_sys)
        if (!locked_sys) begin
            por_cnt <= 8'd0;
            sys_rst <= 1'b1;
        end else begin
            if (por_cnt != 8'hff) por_cnt <= por_cnt + 8'd1;
            sys_rst <= (por_cnt != 8'hff);
        end

    // ------------------------------------------------------------ companion
    wire       sys_strobe, hid_strobe, osd_strobe, sdc_strobe, mcu_start;
    wire [7:0] mcu_data, sys_data, hid_data, sdc_data;

    mcu_spi u_mcu (
        .clk(clk_sys), .reset(sys_rst),
        .spi_io_ss(spi_csn), .spi_io_clk(spi_sck),
        .spi_io_din(spi_mosi), .spi_io_dout(spi_miso),
        .mcu_sys_strobe(sys_strobe), .mcu_hid_strobe(hid_strobe),
        .mcu_osd_strobe(osd_strobe), .mcu_sdc_strobe(sdc_strobe),
        .mcu_start(mcu_start), .mcu_dout(mcu_data),
        .mcu_sys_din(sys_data), .mcu_hid_din(hid_data),
        .mcu_osd_din(8'h00),    .mcu_sdc_din(sdc_data)
    );

    wire       sdc_int;
    wire [7:0] int_ack;
    wire       config_read, pico_ready;
    wire       v_reset, v_fastboot, v_rawcolour, v_swapab, v_menupause;
    wire       v_autosave, v_padmenu, v_savenow;
    wire [1:0] v_model, v_filter, v_screen;
    wire [2:0] v_palette, v_volume;
    wire       menu_combo;
    wire       osd_enabled;      // the overlay is shown (from gb_video)

    sysctrl_gb #(.CONFIG_FILE(CONFIG_FILE)) u_sys (
        .clk(clk_sys), .reset(sys_rst),
        .data_in_strobe(sys_strobe), .data_in_start(mcu_start),
        .data_in(mcu_data), .data_out(sys_data),
        .int_out_n(spi_irqn),
        .int_in({4'b0000, sdc_int, 3'b000}), .int_ack(int_ack),
        // button 0 is the Companion's reset button, button 1 opens its menu
        .buttons({buttons[1] | menu_combo, buttons[0]}),
        .config_read(config_read), .pico_ready(pico_ready),
        .v_reset(v_reset), .v_model(v_model), .v_fastboot(v_fastboot),
        .v_palette(v_palette), .v_rawcolour(v_rawcolour), .v_filter(v_filter),
        .v_screen(v_screen), .v_volume(v_volume), .v_swapab(v_swapab),
        .v_menupause(v_menupause), .v_autosave(v_autosave),
        .v_padmenu(v_padmenu), .v_savenow(v_savenow)
    );

    wire [7:0] gb_buttons;      // {start, select, B, A, down, up, left, right}
    hid_gb #(.HOLD_CYCLES(COMBO_CYCLES)) u_hid (
        .clk(clk_sys), .reset(sys_rst),
        .data_in_strobe(hid_strobe), .data_in_start(mcu_start),
        .data_in(mcu_data), .data_out(hid_data),
        .menu_open(osd_enabled), .swap_ab(v_swapab), .pad_menu_en(v_padmenu),
        .gb_buttons(gb_buttons), .menu_combo(menu_combo)
    );

    // ------------------------------------------------------------ SD card
    wire [7:0]  sd_rstart, sd_wstart, sd_mounted;
    wire [31:0] sd_rsector;
    wire        sd_rbusy, sd_rdone, sd_outen, sd_core_active;
    wire [8:0]  sd_outaddr;
    wire [7:0]  sd_outbyte, sd_inbyte;
    wire [63:0] sd_image_size;

    sd_card #(.CLK_DIV(3'd0), .SIMULATE(SIMULATE)) u_sd (   // card clock 16.9 MHz
        .rstn(!sys_rst), .clk(clk_sys),
        .sdclk(sd_clk), .sdcmd(sd_cmd), .sddat(sd_dat),
        .data_strobe(sdc_strobe), .data_start(mcu_start),
        .data_in(mcu_data), .data_out(sdc_data),
        .irq(sdc_int), .iack(int_ack[3]),
        .image_size(sd_image_size), .image_mounted(sd_mounted),
        .rstart(sd_rstart), .wstart(sd_wstart), .rsector(sd_rsector),
        .rsrc(), .core_active(sd_core_active),
        .rbusy(sd_rbusy), .rdone(sd_rdone),
        .inbyte(sd_inbyte), .outen(sd_outen), .outaddr(sd_outaddr),
        .outbyte(sd_outbyte)
    );

    // ------------------------------------------------------------ loader
    wire        sdram_ready;
    wire        mem_req, mem_we, mem_ack, mem_rvalid;
    wire [20:0] mem_addr;
    wire [31:0] mem_wdata, mem_rdata;
    wire [3:0]  mem_be;
    wire        cart_download, ioctl_wr;
    wire [24:0] ioctl_addr;
    wire [15:0] ioctl_dout;
    wire        core_hold, game_loaded, save_dirty, save_attached, loader_busy;
    wire [2:0]  load_status;
    wire        cram_wr;
    reg         gb_reset = 1'b1;

    gb_loader #(
        .CRAM_BASE(CRAM_BASE), .ROM_LIMIT({9'd0, CRAM_BASE}),
        .CRAM_CLEAR(CRAM_CLEAR), .AUTOSAVE_QUIET(AUTOSAVE_QUIET),
        .AUTOSAVE_MAX(AUTOSAVE_MAX), .REQUEST_TMO(REQUEST_TMO),
        .SETTLE(SD_SETTLE)
    ) u_loader (
        .clk(clk_sys), .reset(sys_rst | !sdram_ready),
        .sd_rstart(sd_rstart), .sd_wstart(sd_wstart), .sd_rsector(sd_rsector),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone), .sd_core_active(sd_core_active),
        .sd_outen(sd_outen), .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte),
        .sd_inbyte(sd_inbyte),
        .image_mounted(sd_mounted), .image_size(sd_image_size),
        .mem_req(mem_req), .mem_we(mem_we), .mem_addr(mem_addr),
        .mem_wdata(mem_wdata), .mem_be(mem_be), .mem_ack(mem_ack),
        .mem_rvalid(mem_rvalid), .mem_rdata(mem_rdata),
        .cart_download(cart_download), .ioctl_wr(ioctl_wr),
        .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout),
        .cram_wr(cram_wr),
        .autosave_en(v_autosave), .save_now(v_savenow), .menu_open(osd_enabled),
        .core_hold(core_hold), .game_loaded(game_loaded), .status(load_status),
        .save_dirty(save_dirty), .save_attached(save_attached), .busy(loader_busy)
    );

    // ------------------------------------------------------------ Game Boy
    // a change of model restarts the machine, as on MiSTer
    reg [1:0]  model_seen = 2'd0;
    reg [7:0]  model_reset = 8'd0;
    always @(posedge clk_sys) begin
        model_seen <= v_model;
        if (sys_rst) model_reset <= 8'd0;
        else if (model_seen != v_model) model_reset <= 8'hff;
        else if (model_reset != 8'd0) model_reset <= model_reset - 8'd1;
    end

    always @(posedge clk_sys)
        gb_reset <= sys_rst | !sdram_ready | v_reset | core_hold |
                    (model_reset != 8'd0);

    wire ce, ce_n, ce_2x, paused;
    wire pause_req = v_menupause && osd_enabled && !gb_reset;
    ce_gen u_ce (.clk_sys(clk_sys), .pause(pause_req), .fast(1'b0),
                 .ce(ce), .ce_n(ce_n), .ce_2x(ce_2x), .paused(paused));

    wire isGBC_game;
    reg  isGBC = 1'b0;
    always @(posedge clk_sys)
        if (gb_reset)
            isGBC <= (v_model == 2'd2) | ((v_model == 2'd0) & isGBC_game);

    wire [14:0] ext_bus_addr;
    wire        ext_bus_a15, cart_rd, cart_wr, cart_oe, nCS, sdram_rd;
    wire [7:0]  cart_do, cart_di;
    wire [15:0] gb_audio_l, gb_audio_r;
    wire        lcd_clkena, lcd_on, lcd_vsync;
    wire [14:0] lcd_data;
    wire [1:0]  lcd_data_gb, lcd_mode;
    wire [1:0]  joy_p54;
    wire        speed, DMA_on;
    wire [7:0]  cart_ram_size;
    wire [63:0] ss_ext_din, ss_ext_dout;
    wire [9:0]  ss_ext_adr;
    wire        ss_ext_wren, ss_ext_rst;

    // the pad's four directions and four buttons, active low, selected by P14/P15
    wire [3:0] joy_dir     = ~{gb_buttons[3], gb_buttons[2], gb_buttons[1], gb_buttons[0]}
                             | {4{joy_p54[0]}};
    wire [3:0] joy_buttons = ~{gb_buttons[7], gb_buttons[6], gb_buttons[5], gb_buttons[4]}
                             | {4{joy_p54[1]}};
    wire [3:0] joy_din = joy_dir & joy_buttons;

    gb u_gb (
        .reset(gb_reset),
        .clk_sys(clk_sys), .ce(ce), .ce_n(ce_n), .ce_2x(ce_2x),
        .joystick(8'd0), .isGBC(isGBC), .real_cgb_boot(1'b0), .isSGB(1'b0),
        .extra_spr_en(1'b0),
        .ext_bus_addr(ext_bus_addr), .ext_bus_a15(ext_bus_a15),
        .cart_rd(cart_rd), .cart_wr(cart_wr), .cart_do(cart_do), .cart_di(cart_di),
        .cart_oe(cart_oe),
        .nCS(nCS), .PHI(), .sdram_rd(sdram_rd),
        .cgb_boot_download(1'b0), .dmg_boot_download(1'b0), .sgb_boot_download(1'b0),
        .ioctl_wr(1'b0), .ioctl_addr(25'd0), .ioctl_dout(16'd0),
        .boot_gba_en(1'b0), .fast_boot_en(v_fastboot),
        .audio_l(gb_audio_l), .audio_r(gb_audio_r), .audio_no_pops(1'b0),
        .megaduck(1'b0),
        .lcd_clkena(lcd_clkena), .lcd_data(lcd_data), .lcd_data_gb(lcd_data_gb),
        .lcd_mode(lcd_mode), .lcd_on(lcd_on), .lcd_vsync(lcd_vsync),
        .joy_p54(joy_p54), .joy_din(joy_din),
        .speed(speed), .DMA_on(DMA_on),
        .gg_reset(1'b0), .gg_en(1'b0), .gg_code(129'd0), .gg_available(),
        .sc_int_clock2(), .serial_clk_in(1'b1), .serial_clk_out(),
        .serial_data_in(1'b1), .serial_data_out(),
        .increaseSSHeaderCount(1'b0), .cart_ram_size(cart_ram_size),
        .save_state(1'b0), .load_state(1'b0), .savestate_number(2'd0),
        .sleep_savestate(), .savestate_ovr(),
        .SaveStateExt_Din(ss_ext_din), .SaveStateExt_Adr(ss_ext_adr),
        .SaveStateExt_wren(ss_ext_wren), .SaveStateExt_rst(ss_ext_rst),
        .SaveStateExt_Dout(ss_ext_dout), .SaveStateExt_load(),
        .Savestate_CRAMAddr(), .Savestate_CRAMRdEn(), .Savestate_CRAMRWrEn(),
        .Savestate_CRAMWriteData(), .Savestate_CRAMReadData(16'd0),
        .SAVE_out_Din(), .SAVE_out_Dout(64'd0), .SAVE_out_Adr(), .SAVE_out_rnw(),
        .SAVE_out_ena(), .SAVE_out_be(), .SAVE_out_done(1'b0),
        .savestate_sdram_busy(1'b0), .rewind_on(1'b0), .rewind_active(1'b0)
    );

    wire [22:0] mbc_addr;
    wire        is_cram_addr, cram_rd;
    wire [16:0] cram_addr;
    wire [7:0]  sdram_cart_dout;

    // MBC3 clock: about 32768 Hz. The time is not kept in the save file.
    reg       ce_32k;
    reg [9:0] ce_32k_div = 10'd0;
    always @(posedge clk_sys) begin
        ce_32k_div <= ce_32k_div + 10'd1;
        ce_32k <= ce_32k_div == 10'd0;
    end

    cart_top u_cart (
        .reset(gb_reset),
        .clk_sys(clk_sys), .ce_cpu(ce), .ce_cpu2x(ce_2x), .speed(speed),
        .megaduck(1'b0), .duck_md0_mode(1'b0), .mapper_sel(3'd0),
        .cart_addr(ext_bus_addr), .cart_a15(ext_bus_a15), .cart_rd(cart_rd),
        .cart_wr(cart_wr), .cart_do(cart_do), .cart_di(cart_di), .cart_oe(cart_oe),
        .nCS(nCS),
        .mbc_addr(mbc_addr),
        .dn_write(), .cart_ready(),
        .is_cram_addr(is_cram_addr), .cram_rd(cram_rd), .cram_wr(cram_wr),
        .cram_bram_wr(), .cram_addr(cram_addr),
        .cart_download(cart_download),
        .ram_mask_file(), .ram_size(cart_ram_size), .has_save(), .bram_save(),
        .isGBC_game(isGBC_game), .isSGB_game(),
        .ioctl_download(cart_download), .ioctl_wr(ioctl_wr),
        .ioctl_addr(ioctl_addr), .ioctl_dout(ioctl_dout), .ioctl_wait(),
        .bk_wr(1'b0), .bk_rtc_wr(1'b0), .bk_addr(17'd0), .bk_data(16'd0), .bk_q(),
        .img_size(64'd0),
        .rom_di(sdram_cart_dout),
        .joystick_analog_0(16'd0),
        .ce_32k(ce_32k), .RTC_time(33'd0), .RTC_timestampOut(),
        .RTC_savedtimeOut(), .RTC_inuse(),
        .SaveStateExt_Din(ss_ext_din), .SaveStateExt_Adr(ss_ext_adr),
        .SaveStateExt_wren(ss_ext_wren), .SaveStateExt_rst(ss_ext_rst),
        .SaveStateExt_Dout(ss_ext_dout),
        .savestate_load(1'b0), .savestate_ovr(1'b0),
        .Savestate_CRAMAddr(20'd0), .Savestate_CRAMRWrEn(1'b0),
        .Savestate_CRAMWriteData(16'd0), .Savestate_CRAM_Q(),
        .rumbling()
    );

    // ------------------------------------------------------------ SDRAM
    wire        lp_req, lp_ack, lp_we, lp_rvalid;
    wire [20:0] lp_addr;
    wire [31:0] lp_wdata, lp_rdata;
    wire [3:0]  lp_be;
    wire        gb_running = !gb_reset && !paused;

    sdram_ctrl u_sdram (
        .clk(clk_sys), .resetn(!sys_rst), .ready(sdram_ready),
        .cart_rd_strobe(sdram_rd & ~gb_reset), .cart_wr_strobe(cram_wr & ~gb_reset),
        .cart_addr(is_cram_addr ? (CRAM_BASE | {6'd0, cram_addr}) : mbc_addr),
        .cart_din(cart_di), .cart_dout(sdram_cart_dout),
        .lp_block(gb_running & ~sdram_rd), .pd_en(1'b0), .sr_req(1'b0),
        .lp_req(lp_req), .lp_ack(lp_ack), .lp_we(lp_we), .lp_addr(lp_addr),
        .lp_wdata(lp_wdata), .lp_be(lp_be), .lp_rdata(lp_rdata),
        .lp_rvalid(lp_rvalid),
        .O_sdram_clk(O_sdram_clk), .O_sdram_cke(O_sdram_cke),
        .O_sdram_cs_n(O_sdram_cs_n), .O_sdram_ras_n(O_sdram_ras_n),
        .O_sdram_cas_n(O_sdram_cas_n), .O_sdram_wen_n(O_sdram_wen_n),
        .O_sdram_dqm(O_sdram_dqm), .O_sdram_addr(O_sdram_addr),
        .O_sdram_ba(O_sdram_ba), .IO_sdram_dq(IO_sdram_dq),
        .clk_sdram_p(clk_sys_p)
    );

    // ------------------------------------------------------------ framebuffer
    wire       vs_tgl, line_req_tgl;
    wire [7:0] line_req_no;
    reg  [2:0] vs_sync;
    always @(posedge clk_sys) vs_sync <= {vs_sync[1:0], vs_tgl};
    wire vs_event = vs_sync[2] ^ vs_sync[1];

    wire [1:0]  rd_buf;
    wire        wq_empty, wq_pop;
    wire [20:0] wq_addr;
    wire [31:0] wq_data;
    wire [5:0]  wq_level;

    fb_writer #(.FB_BASE_W(FB_BASE_W)) u_fbw (
        .clk(clk_sys), .reset(gb_reset), .ce(ce), .isGBC(isGBC),
        .lcd_clkena(lcd_clkena), .lcd_data(lcd_data), .lcd_mode(lcd_mode),
        .lcd_on(lcd_on), .lcd_vsync(lcd_vsync),
        .vs_event(vs_event), .rd_buf(rd_buf), .newest(),
        .wq_empty(wq_empty), .wq_addr(wq_addr), .wq_data(wq_data),
        .wq_level(wq_level), .wq_pop(wq_pop), .fb_en(1'b1),
        .px_we(), .px_first(), .px_data()
    );

    wire [7:0]  lb_raddr;
    wire [31:0] lb_q;
    memsys #(.FB_BASE_W(FB_BASE_W)) u_mem (
        .clk(clk_sys), .reset(sys_rst),
        .lp_req(lp_req), .lp_ack(lp_ack), .lp_we(lp_we), .lp_addr(lp_addr),
        .lp_wdata(lp_wdata), .lp_be(lp_be), .lp_rdata(lp_rdata),
        .lp_rvalid(lp_rvalid),
        .wq_empty(wq_empty), .wq_addr(wq_addr), .wq_data(wq_data),
        .wq_level(wq_level), .wq_pop(wq_pop),
        .rv_req(mem_req), .rv_we(mem_we), .rv_addr(mem_addr),
        .rv_wdata(mem_wdata), .rv_be(mem_be), .rv_ack(mem_ack),
        .rv_rvalid(mem_rvalid),
        .line_req_tgl(line_req_tgl), .line_req_no(line_req_no), .rd_buf(rd_buf),
        .vclk(clk_pixel), .lb_raddr(lb_raddr), .lb_q(lb_q)
    );
    assign mem_rdata = lp_rdata;

    // ------------------------------------------------------------ picture
    wire running = game_loaded && load_status == 3'd2 && !v_reset;
    // line of the status text (tools/make_text.py)
    wire [2:0] message =
        !config_read                          ? 3'd1 :
        load_status == 3'd1                   ? 3'd3 :
        load_status == 3'd3                   ? 3'd4 :
        load_status == 3'd4                   ? 3'd5 :
        !game_loaded                          ? 3'd2 :
        v_reset                               ? 3'd6 : 3'd7;

    // video reset, synchronous to clk_sys, for the overlay's write side
    gb_video #(.P480(P480), .TEXT_FILE(TEXT_FILE)) u_video (
        .clk(clk_pixel), .cx(cx), .cy(cy), .rgb(rgb),
        .line_req_tgl(line_req_tgl), .line_req_no(line_req_no), .vs_tgl(vs_tgl),
        .lb_addr(lb_raddr), .lb_q(lb_q),
        .is_gbc(isGBC), .dmg_palette(v_palette), .raw_colour(v_rawcolour),
        .filter(v_filter), .screen(v_screen),
        .show_game(running), .message(message),
        .clk_sys(clk_sys), .reset_sys(sys_rst),
        .osd_strobe(osd_strobe), .osd_start(mcu_start), .osd_data(mcu_data),
        .osd_enabled(osd_enabled)
    );

    // ------------------------------------------------------------ audio
    wire        unused_clk_audio;
    wire [15:0] aud_l, aud_r;
    audio_out u_audio (
        .clk(clk_sys), .ce(ce), .mute(gb_reset | paused),
        .in_l(gb_audio_l), .in_r(gb_audio_r), .volume(v_volume),
        .clk_audio(unused_clk_audio), .out_l(aud_l), .out_r(aud_r),
        .smp(), .mono8()
    );

    // 48 kHz made in the pixel domain; samples are accepted once stable and
    // handed over half a period before the rise the HDMI encoder takes them on.
    // clk_audio is a signal, not a clock: the encoder samples it with clk_pixel.
    localparam [10:0] AUD_HALF = P480 ? 11'd280 : 11'd773;
    reg [10:0] aud_div = 11'd0;
    reg [31:0] aud_s1, aud_s2, aud_hold;
    initial clk_audio = 1'b0;
    always @(posedge clk_pixel) begin
        aud_s1 <= {aud_l, aud_r};
        aud_s2 <= aud_s1;
        if (aud_s1 == aud_s2) aud_hold <= aud_s2;
        if (aud_div == AUD_HALF) begin
            aud_div <= 11'd0;
            clk_audio <= ~clk_audio;
            if (clk_audio) {audio_l, audio_r} <= aud_hold;     // falling edge
        end else
            aud_div <= aud_div + 11'd1;
    end

    // ------------------------------------------------------------ LEDs
    reg [24:0] beat = 25'd0;
    always @(posedge clk_sys) beat <= beat + 25'd1;
    // 0 heartbeat, 1 companion has read the config, 2 SD transfer for the
    // cartridge or save, 3 game running, 4 save file attached,
    // 5 cartridge RAM changed and not yet written
    assign leds = {save_attached & save_dirty, save_attached, running & !paused,
                   loader_busy, config_read, beat[24]};

    wire unused = &{1'b0, pico_ready, locked_pixel, sys_data[0], cart_oe, DMA_on,
                    cram_rd, lcd_data_gb, unused_clk_audio};
endmodule
