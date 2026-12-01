// Everything between the BBC core and the outside world that is not video or
// SDRAM: the Companion (SPI, system control, input, SD card), the keyboard and
// joysticks, the pretend SD card for MMFS, the ROM copy from flash with the ROM
// files from the card over it, and the order things start in. All in the core's
// 48 MHz clock.
//
// mcu_spi (MiSTeryNano) and sd_card, sd_rw, sdcmd_ctrl (NanoMig) are used
// unchanged from the project's refs/ submodules.
`default_nettype none
module bbc_io #(
    // Gowin reads memory files from the folder of the source file (rtl/)
    parameter CONFIG_FILE = "../gen/config.hex",
    parameter [31:0] RUN_TIMEOUT = 32'd240_000_000,
    parameter [23:0] POWER_CLOCKS = 24'd480_000,
    parameter [23:0] HOLD_CLOCKS = 24'd4_800_000,
    parameter [23:0] FLASH_ADDR = 24'h600000,
    parameter [18:0] ROM_LENGTH = 19'h40000,
    parameter [18:0] ROM_CHECK_AT = 19'h13ffd,
    parameter [31:0] BREAK_CLOCKS = 32'd1_000_000,
    parameter [31:0] SHIFT_CLOCKS = 32'd96_000_000,
    parameter [31:0] DETECT_DELAY = 32'd9_600_000,
    parameter [31:0] DROP_DELAY = 32'd4_800_000,
    // ROM files are read this long after the last change in their slots
    parameter [23:0] ROM_QUIET = 24'd4_800_000,
    parameter [2:0]  SD_CLK_DIV = 3'd1,            // 12 MHz card clock
    parameter        SD_SIMULATE = 0               // 1 in simulation only
) (
    input  wire        clk,
    input  wire        por,            // PLLs not locked

    // the Companion
    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,
    input  wire [1:0]  buttons,        // board buttons S1, S2

    // the SD card
    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // the configuration flash
    output wire        flash_cs_n,
    output wire        flash_sck,
    output wire        flash_mosi,
    inout  wire        flash_miso,
    output wire        flash_hold_n,
    output wire        flash_wp_n,

    // the SDRAM: ROM writes and refresh
    input  wire        mem_ready,
    output wire        rom_busy,
    output wire [18:0] rom_addr,
    output wire [7:0]  rom_data,
    output wire        rom_stb,
    output wire        rom_we_n,
    output wire        sdram_refresh,

    // the core
    output wire        powerup_reset_n,
    output wire        hard_reset_n,
    input  wire        kbd_clken_1mhz,
    input  wire        kbd_autoscan_n,
    input  wire [6:0]  kbd_pa,
    output wire        kbd_pa7,
    output wire        kbd_ca2,
    output wire        kbd_rst_n,
    input  wire        beeb_sd_ss_n,
    input  wire        beeb_sd_sck,
    input  wire        beeb_sd_mosi,
    output wire        beeb_sd_miso,
    output wire [4:0]  joystick1,
    output wire [4:0]  joystick2,
    output wire        analog_js1,
    output wire        analog_js2,
    output wire [11:0] adc_ch0,
    output wire [11:0] adc_ch1,
    output wire [11:0] adc_ch2,
    output wire [11:0] adc_ch3,
    output wire        fire1_n,
    output wire        fire2_n,
    output wire        copro,
    output reg  [9:0]  volume,
    output wire [2:0]  sound,          // F12 "Sound"
    input  wire        caps_led,
    input  wire        shift_led,

    // the video side
    output wire        osd_strobe,
    output wire        osd_start,
    output wire [7:0]  osd_data,
    input  wire        osd_enabled,
    output wire [1:0]  video_mode,
    output wire [1:0]  video_status,

    output wire [5:0]  leds_n
);
    // reset for everything here: from the PLLs, released on this clock
    reg [7:0] reset_pipe = 8'hff;
    always @(posedge clk or posedge por)
        if (por) reset_pipe <= 8'hff;
        else reset_pipe <= {reset_pipe[6:0], 1'b0};
    wire reset = reset_pipe[7];

    // ---- the Companion ---------------------------------------------------
    wire       sys_strobe, hid_strobe, sdc_strobe, start;
    wire [7:0] mcu_data, sys_data, hid_data, sdc_data;

    mcu_spi mcu (
        .clk(clk), .reset(reset),
        .spi_io_ss(spi_csn), .spi_io_clk(spi_sck),
        .spi_io_din(spi_mosi), .spi_io_dout(spi_miso),
        .mcu_sys_strobe(sys_strobe), .mcu_hid_strobe(hid_strobe),
        .mcu_osd_strobe(osd_strobe), .mcu_sdc_strobe(sdc_strobe),
        .mcu_start(start), .mcu_dout(mcu_data),
        .mcu_sys_din(sys_data), .mcu_hid_din(hid_data),
        .mcu_osd_din(8'h00),    .mcu_sdc_din(sdc_data)
    );
    assign osd_start = start;
    assign osd_data = mcu_data;

    wire       sdc_int, config_read;
    wire [7:0] int_ack;
    wire [1:0] mcu_leds;
    wire       val_reset, val_break, val_boot, val_reload, val_autoboot;
    wire [1:0] val_joy_mode, val_disk_format;
    wire       val_joy_swap, val_write_protect;
    wire [2:0] val_volume;

    bbc_sysctrl #(
        .CONFIG_FILE(CONFIG_FILE), .RUN_TIMEOUT(RUN_TIMEOUT)
    ) sysctrl (
        .clk(clk), .reset(reset),
        .data_in_strobe(sys_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(sys_data),
        .int_out_n(spi_irqn),
        .int_in({4'b0000, sdc_int, 3'b000}), .int_ack(int_ack),
        .buttons(buttons), .leds(mcu_leds), .config_read(config_read),
        .val_reset(val_reset), .val_break(val_break),
        .val_boot_pulse(val_boot), .val_reload_pulse(val_reload),
        .val_autoboot(val_autoboot), .val_joy_mode(val_joy_mode),
        .val_joy_swap(val_joy_swap), .val_disk_format(val_disk_format),
        .val_write_protect(val_write_protect), .val_copro(copro),
        .val_volume(val_volume), .val_video(video_mode), .val_sound(sound)
    );

    always @(posedge clk)
        case (val_volume)
            3'd0: volume <= 10'd0;
            3'd1: volume <= 10'd64;       // -24 dB
            3'd2: volume <= 10'd128;      // -18 dB
            3'd3: volume <= 10'd256;      // -12 dB, upstream's line level
            default: volume <= 10'd1023;
        endcase

    wire       key_strobe, key_pressed;
    wire [6:0] key_code;
    wire [7:0] joy0, joy1, joy0_x, joy0_y, joy1_x, joy1_y;
    // the overlay flag comes from the same clock (bbc_video's write side)
    bbc_hid hid (
        .clk(clk), .reset(reset),
        .data_in_strobe(hid_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(hid_data),
        .release_all(osd_enabled),
        .key_strobe(key_strobe), .key_code(key_code), .key_pressed(key_pressed),
        .joy0(joy0), .joy1(joy1), .joy0_x(joy0_x), .joy0_y(joy0_y),
        .joy1_x(joy1_x), .joy1_y(joy1_y)
    );

    wire [5:0] joy_keys;
    bbc_joystick joystick (
        .clk(clk), .mode(val_joy_mode), .swap(val_joy_swap),
        .joy0(joy0), .joy1(joy1), .joy0_x(joy0_x), .joy0_y(joy0_y),
        .joy1_x(joy1_x), .joy1_y(joy1_y),
        .joystick1(joystick1), .joystick2(joystick2),
        .analog_js1(analog_js1), .analog_js2(analog_js2),
        .adc_ch0(adc_ch0), .adc_ch1(adc_ch1),
        .adc_ch2(adc_ch2), .adc_ch3(adc_ch3),
        .fire1_n(fire1_n), .fire2_n(fire2_n), .joy_keys(joy_keys)
    );

    wire shift_boot, autobooting;
    bbc_keyboard #(
        .BREAK_CLOCKS(BREAK_CLOCKS), .SHIFT_CLOCKS(SHIFT_CLOCKS)
    ) keyboard (
        .clk(clk), .reset(reset),
        .key_strobe(key_strobe), .key_code(key_code), .key_pressed(key_pressed),
        .release_all(osd_enabled),
        .break_hold(val_break), .boot_disk(val_boot), .shift_boot(shift_boot),
        .joy_keys(joy_keys),
        .clken_1mhz(kbd_clken_1mhz), .autoscan_n(kbd_autoscan_n), .pa(kbd_pa),
        .pa7(kbd_pa7), .ca2(kbd_ca2), .rst_n(kbd_rst_n),
        .autobooting(autobooting)
    );

    // ---- the card, shared between the Companion and the Beeb -------------
    wire [7:0]  sd_image_mounted;
    wire [63:0] sd_image_size;
    wire [1:0]  mmc_rstart, mmc_wstart;
    wire [31:0] mmc_rsector;
    wire        mmc_idle;
    wire        files_want, files_reload, files_refresh;
    wire [5:0]  files_rstart;       // card slots 2 to 7: the ROM files
    wire [31:0] files_rsector;
    wire        sd_rbusy, sd_rdone, sd_outen;
    wire [8:0]  sd_outaddr;
    wire [7:0]  sd_outbyte, sd_inbyte;

    sd_card #(.CLK_DIV(SD_CLK_DIV), .SIMULATE(SD_SIMULATE)) card (
        .rstn(!reset), .clk(clk),
        .sdclk(sd_clk), .sdcmd(sd_cmd), .sddat(sd_dat),
        .data_strobe(sdc_strobe), .data_start(start),
        .data_in(mcu_data), .data_out(sdc_data),
        .irq(sdc_int), .iack(int_ack[3]),
        .image_size(sd_image_size), .image_mounted(sd_image_mounted),
        .rstart({files_rstart, mmc_rstart}), .wstart({6'd0, mmc_wstart}),
        .rsector(files_rstart != 6'd0 ? files_rsector : mmc_rsector),
        .rsrc(), .rbusy(sd_rbusy), .rdone(sd_rdone),
        .inbyte(sd_inbyte), .outen(sd_outen), .outaddr(sd_outaddr),
        .outbyte(sd_outbyte)
    );

    wire media_changed, drive0_present, disk_active;
    bbc_mmc #(
        .DETECT_DELAY(DETECT_DELAY), .DROP_DELAY(DROP_DELAY)
    ) mmc (
        .clk(clk), .reset(reset),
        .spi_ss_n(beeb_sd_ss_n), .spi_sck(beeb_sd_sck),
        .spi_mosi(beeb_sd_mosi), .spi_miso(beeb_sd_miso),
        .image_mounted(sd_image_mounted[1:0]), .image_size(sd_image_size),
        .disk_format(val_disk_format), .write_protect(val_write_protect),
        .sd_rstart(mmc_rstart), .sd_wstart(mmc_wstart),
        .sd_rsector(mmc_rsector), .hold(files_want), .idle(mmc_idle),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone), .sd_outen(sd_outen),
        .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte),
        .sd_inbyte(sd_inbyte),
        .media_changed(media_changed), .drive0_present(drive0_present),
        .passthrough(), .is_dsd(), .activity(disk_active)
    );

    // ---- ROMs and the order of starting ------------------------------------
    wire rom_start, rom_done, rom_ok;
    wire        flash_busy, flash_done, flash_stb, flash_we_n;
    wire [18:0] flash_addr;
    wire [7:0]  flash_data;
    bbc_rom_loader #(
        .FLASH_ADDR(FLASH_ADDR), .LENGTH(ROM_LENGTH), .CHECK_AT(ROM_CHECK_AT)
    ) roms (
        .clk(clk), .reset(reset), .start(rom_start),
        .busy(flash_busy), .done(flash_done), .ok(rom_ok),
        .cs_n(flash_cs_n), .sck(flash_sck), .mosi(flash_mosi),
        .miso(flash_miso), .hold_n(flash_hold_n), .wp_n(flash_wp_n),
        .mem_addr(flash_addr), .mem_data(flash_data),
        .mem_stb(flash_stb), .mem_we_n(flash_we_n)
    );

    // the flash copy and then the files in card slots 2 to 7, as one loader
    bbc_rom_files #(
        .QUIET_CLOCKS(ROM_QUIET), .COOL_CLOCKS(DROP_DELAY[23:0])
    ) rom_files (
        .clk(clk), .reset(reset),
        .image_mounted(sd_image_mounted[7:2]), .image_size(sd_image_size),
        .start(rom_start), .busy(rom_busy), .done(rom_done),
        .reload(files_reload),
        .flash_busy(flash_busy), .flash_done(flash_done), .flash_ok(rom_ok),
        .flash_addr(flash_addr), .flash_data(flash_data),
        .flash_stb(flash_stb), .flash_we_n(flash_we_n),
        .mem_addr(rom_addr), .mem_data(rom_data),
        .mem_stb(rom_stb), .mem_we_n(rom_we_n), .refresh(files_refresh),
        .card_want(files_want), .card_idle(mmc_idle),
        .sd_rstart(files_rstart), .sd_rsector(files_rsector),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone), .sd_outen(sd_outen),
        .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte)
    );
    wire control_refresh;
    assign sdram_refresh = control_refresh | files_refresh;

    // the SDRAM controller's ready flag comes from its 96 MHz clock
    reg mem_ready_a = 1'b0, mem_ready_s = 1'b0;
    always @(posedge clk) begin
        mem_ready_a <= mem_ready;
        mem_ready_s <= mem_ready_a;
    end

    bbc_control #(
        .POWER_CLOCKS(POWER_CLOCKS), .HOLD_CLOCKS(HOLD_CLOCKS)
    ) control (
        .clk(clk), .reset(reset),
        .mem_ready(mem_ready_s),
        .rom_start(rom_start), .rom_busy(rom_busy), .rom_done(rom_done),
        .rom_ok(rom_ok),
        .val_reset(val_reset), .reload(val_reload | files_reload),
        .button(buttons[0]),
        .media_changed(media_changed), .copro(copro),
        .autoboot(val_autoboot), .drive0_present(drive0_present),
        .powerup_reset_n(powerup_reset_n), .hard_reset_n(hard_reset_n),
        .refresh(control_refresh), .shift_boot(shift_boot),
        .status(video_status)
    );

    // LEDs (low = lit): alive, Companion has read the configuration, ROMs in
    // place, disc activity, CAPS LOCK, SHIFT LOCK
    reg [25:0] beat = 26'd0;
    always @(posedge clk) beat <= beat + 26'd1;
    assign leds_n = ~{shift_led, caps_led, disk_active,
                      rom_done && rom_ok, config_read, beat[25]};
endmodule
`default_nettype wire
