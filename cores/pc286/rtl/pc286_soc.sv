// The whole 286 machine without the board's clocks, memory controller and HDMI
// transmitter: the companion side, the PC, the overlay and the sound mix. This is what
// the simulator (sim/) builds, and pc286_top.sv puts on the board.
//
// Copyright (C) 2026. GPL-3.0-or-later. The sound crossing follows tang_top.sv of
// 286-on-tang-nano20k (GPL-3.0-or-later).
`timescale 1ns/1ps
module pc286_soc #(
    parameter int CLK_HZ = 24_300_000,
    parameter BIOS_HEX = "bios16.hex",
    parameter FONT_HEX = "vga8x16.hex",
    parameter CONFIG_HEX = "config.hex",
    parameter HID_TABLE = "hid_table.hex",
    parameter int SD_SIM = 0
) (
    input  wire        clk,             // CPU and companion
    input  wire        clk_pix,         // 25.2 MHz
    input  wire        por,             // power-on reset, synchronous to clk
    input  wire        mem_ready,       // the SDRAM has been set up
    input  wire [1:0]  buttons,         // bit 1: menu, bit 0: reset button of the companion
    output wire [5:0]  leds,
    // picture and sound, pixel clock
    input  wire [9:0]  cx, cy,
    output wire [23:0] rgb,
    output wire        hsync, vsync,
    output wire [15:0] audio,
    // companion
    input  wire        spi_csn, spi_sck, spi_mosi,
    output wire        spi_miso, spi_irqn,
    // SD card
    output wire        sd_clk,
`ifdef SDSPLIT
    output wire        sd_cmd,
    input  wire        sd_cmd_in,
    output wire [3:0]  sd_dat,
    input  wire [3:0]  sd_dat_in,
`else
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,
`endif
    // SDRAM controller
    output wire        ram_req, ram_read, ram_write, ram_burst,
    output wire [22:0] ram_addr,
    output wire [31:0] ram_wdata,
    output wire [3:0]  ram_wmask,
    input  wire [31:0] ram_rdata,
    input  wire [127:0] ram_brdata,
    input  wire        ram_complete,
    output wire        ram_refresh,
    // the BIOS' text, for the simulator
    output wire        dbg_char_valid,
    output wire [7:0]  dbg_char
);
    wire        system_reset, boot_c_first, joystick_on, pad_mouse;
    wire [1:0]  volume;

    // the PC is held while the companion says so and until the memory works
    reg [2:0] reset_s = 3'b111;
    always @(posedge clk) reset_s <= {reset_s[1:0], por || system_reset || !mem_ready};
    wire reset = reset_s[2];

    wire        osd_open, osd_strobe, mcu_start;
    wire [7:0]  mcu_data;
    wire        sc_valid, sc_ready, mouse_valid;
    wire [7:0]  sc_data, mouse_dx, mouse_dy, joy0, joy1;
    wire [2:0]  mouse_btn;
    wire [1:0]  joy_seen;
    wire [7:0]  card_rstart, card_wstart, card_inbyte, card_outbyte, image_mounted;
    wire [31:0] card_rsector;
    wire [63:0] image_size;
    wire        card_rbusy, card_rdone, card_outen;
    wire [8:0]  card_outaddr;
    wire        disk_activity, halted, speaker, opl_sample;
    wire signed [15:0] opl_snd;
    wire [23:0] rgb_pc;

    companion_pc #(.CONFIG_HEX(CONFIG_HEX), .HID_TABLE(HID_TABLE), .CLK_HZ(CLK_HZ), .SD_SIM(SD_SIM)) companion (
        .clk(clk), .reset(por), .machine_reset(reset),
        .spi_csn(spi_csn), .spi_sck(spi_sck), .spi_mosi(spi_mosi), .spi_miso(spi_miso), .spi_irqn(spi_irqn),
        .buttons(buttons),
        .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat),
`ifdef SDSPLIT
        .sd_cmd_in(sd_cmd_in), .sd_dat_in(sd_dat_in),
`endif
        .system_reset(system_reset), .boot_c_first(boot_c_first), .volume(volume), .joystick_on(joystick_on), .pad_mouse(pad_mouse),
        .osd_open(osd_open), .osd_strobe(osd_strobe), .mcu_start(mcu_start), .mcu_data(mcu_data),
        .sc_valid(sc_valid), .sc_data(sc_data), .sc_ready(sc_ready),
        .mouse_valid(mouse_valid), .mouse_btn(mouse_btn), .mouse_dx(mouse_dx), .mouse_dy(mouse_dy),
        .joy_seen(joy_seen), .joy0(joy0), .joy1(joy1),
        .sd_rstart(card_rstart), .sd_wstart(card_wstart), .sd_rsector(card_rsector),
        .sd_rbusy(card_rbusy), .sd_rdone(card_rdone), .sd_outen(card_outen),
        .sd_outaddr(card_outaddr), .sd_outbyte(card_outbyte), .sd_inbyte(card_inbyte),
        .image_mounted(image_mounted), .image_size(image_size));

    pc286_system #(.CLK_HZ(CLK_HZ), .BIOS_HEX(BIOS_HEX), .FONT_HEX(FONT_HEX)) machine (
        .clk(clk), .reset(reset), .por(por), .clk_pix(clk_pix), .cx(cx), .cy(cy), .rgb(rgb_pc),
        .hsync(hsync), .vsync(vsync), .speaker(speaker), .opl_snd(opl_snd), .opl_sample(opl_sample),
        .kbd_valid(sc_valid), .kbd_data(sc_data), .kbd_ready(sc_ready),
        .hid_mouse_valid(mouse_valid), .hid_mouse_btn(mouse_btn), .hid_mouse_dx(mouse_dx), .hid_mouse_dy(mouse_dy),
        .joystick_on(joystick_on), .joy_seen(joy_seen), .joy0(joy0), .joy1(joy1),
        .boot_c_first(boot_c_first), .image_mounted(image_mounted), .image_size(image_size),
        .sd_rstart(card_rstart), .sd_wstart(card_wstart), .sd_rsector(card_rsector),
        .sd_rbusy(card_rbusy), .sd_rdone(card_rdone), .sd_outen(card_outen),
        .sd_outaddr(card_outaddr), .sd_outbyte(card_outbyte), .sd_inbyte(card_inbyte),
        .disk_activity(disk_activity),
        .dbg_char_valid(dbg_char_valid), .dbg_char(dbg_char), .halted(halted),
        .sd_req(ram_req), .sd_read(ram_read), .sd_write(ram_write), .sd_burst(ram_burst), .sd_addr(ram_addr),
        .sd_wdata(ram_wdata), .sd_wmask(ram_wmask), .sd_rdata(ram_rdata), .sd_brdata(ram_brdata),
        .sd_complete(ram_complete), .sd_refresh(ram_refresh));

    osd_pc osd (
        .clk(clk), .reset(por), .data_in_strobe(osd_strobe), .data_in_start(mcu_start), .data_in(mcu_data),
        .enabled(osd_open), .clk_pix(clk_pix), .cx(cx), .cy(cy), .rgb_in(rgb_pc), .rgb_out(rgb));

    // ── sound: AdLib and Sound Blaster come on the CPU clock: each new sample is held and
    //    announced by a toggle, and taken on the pixel clock when the toggle has arrived ──
    reg signed [15:0] snd_hold;
    reg        snd_tgl = 1'b0;
    always @(posedge clk) if (opl_sample) begin snd_hold <= opl_snd; snd_tgl <= !snd_tgl; end
    reg [2:0]  snd_tgl_s;
    reg [1:0]  spk_s, vol_s0, vol_s;
    reg signed [15:0] snd_pix;
    reg signed [16:0] mix;
    always @(posedge clk_pix) begin
        snd_tgl_s <= {snd_tgl_s[1:0], snd_tgl};
        if (snd_tgl_s[2] != snd_tgl_s[1]) snd_pix <= snd_hold;
        spk_s <= {spk_s[0], speaker && !reset};
        vol_s0 <= volume; vol_s <= vol_s0;
        mix <= snd_pix + (spk_s[1] ? 17'sd6144 : 17'sd0);
    end
    wire signed [15:0] full = mix[16] != mix[15] ? {mix[16], {15{!mix[16]}}} : mix[15:0];
    wire signed [15:0] loud = full[15] != full[14] ? {full[15], {15{!full[15]}}} : {full[14:0], 1'b0};
    assign audio = vol_s == 2'd0 ? 16'd0 : vol_s == 2'd1 ? {{2{full[15]}}, full[15:2]} : vol_s == 2'd2 ? full : loud;

    // LEDs, on when 1: PC running, disk in use, CPU halted, menu open, A: and C: images
    reg [1:0] have_q;
    always @(posedge clk) begin
        if (image_mounted[0]) have_q[0] <= |image_size;
        if (image_mounted[1]) have_q[1] <= |image_size;
        if (por) have_q <= 2'b00;
    end
    assign leds = {have_q, osd_open, halted && !reset, disk_activity, !reset};
endmodule
