// The companion side of the 286 machine, board independent: SPI receiver, system
// control, input, and the SD card shared between the companion's file system and the
// machine's disks (vdisk.sv, inside the machine). The overlay (SPI target 2) lives with
// the video; its bytes are passed on. All on one clock, reset at power-on only.
//
// mcu_spi.v, sd_card.v, sd_rw.v and sdcmd_ctrl.v are NanoMig's, unchanged
// (cores/amiga500/upstream/src/misc).
//
// Copyright (C) 2026. GPL-3.0-or-later.
`timescale 1ns/1ps
module companion_pc #(
    parameter CONFIG_HEX = "config.hex",
    parameter HID_TABLE = "hid_table.hex",
    parameter int CLK_HZ = 24_300_000,
    parameter [2:0] CLK_DIV = 3'd0,
    parameter int SD_SIM = 0                 // 1: the card driver's short start-up, for simulation
) (
    input  wire        clk,
    input  wire        reset,                // power-on
    input  wire        machine_reset,
    // the companion
    input  wire        spi_csn, spi_sck, spi_mosi,
    output wire        spi_miso, spi_irqn,
    input  wire [1:0]  buttons,
    // the card
    output wire        sd_clk,
`ifdef SDSPLIT                              // simulation: the two directions apart
    output wire        sd_cmd,
    input  wire        sd_cmd_in,
    output wire [3:0]  sd_dat,
    input  wire [3:0]  sd_dat_in,
`else
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,
`endif
    // settings
    output wire        system_reset,
    output wire        boot_c_first,
    output wire [1:0]  volume,
    output wire        joystick_on,
    output wire        pad_mouse,
    // input
    input  wire        osd_open,
    output wire        osd_strobe,
    output wire        mcu_start,
    output wire [7:0]  mcu_data,
    output wire        sc_valid,
    output wire [7:0]  sc_data,
    input  wire        sc_ready,
    output wire        mouse_valid,
    output wire [2:0]  mouse_btn,
    output wire [7:0]  mouse_dx, mouse_dy,
    output wire [1:0]  joy_seen,
    output wire [7:0]  joy0, joy1,
    // the machine's disks
    input  wire [7:0]  sd_rstart, sd_wstart,
    input  wire [31:0] sd_rsector,
    output wire        sd_rbusy, sd_rdone, sd_outen,
    output wire [8:0]  sd_outaddr,
    output wire [7:0]  sd_outbyte,
    input  wire [7:0]  sd_inbyte,
    output wire [7:0]  image_mounted,
    output wire [63:0] image_size
);
    wire       sys_strobe, hid_strobe, sdc_strobe;
    wire [7:0] sys_data, hid_data, sdc_data;

    mcu_spi mcu (
        .clk(clk), .reset(reset),
        .spi_io_ss(spi_csn), .spi_io_clk(spi_sck), .spi_io_din(spi_mosi), .spi_io_dout(spi_miso),
        .mcu_sys_strobe(sys_strobe), .mcu_hid_strobe(hid_strobe),
        .mcu_osd_strobe(osd_strobe), .mcu_sdc_strobe(sdc_strobe),
        .mcu_start(mcu_start), .mcu_dout(mcu_data),
        .mcu_sys_din(sys_data), .mcu_hid_din(hid_data), .mcu_osd_din(8'h00), .mcu_sdc_din(sdc_data));

    wire       sdc_int;
    wire [7:0] int_ack;
    sysctrl_pc #(.CONFIG_HEX(CONFIG_HEX)) sysctrl (
        .clk(clk), .reset(reset),
        .data_in_strobe(sys_strobe), .data_in_start(mcu_start), .data_in(mcu_data), .data_out(sys_data),
        .int_out_n(spi_irqn), .int_in({4'b0000, sdc_int, 3'b000}), .int_ack(int_ack),
        .buttons(buttons), .system_reset(system_reset), .boot_c_first(boot_c_first),
        .volume(volume), .joystick_on(joystick_on), .pad_mouse(pad_mouse));

    hid_pc #(.CLK_HZ(CLK_HZ), .HID_TABLE(HID_TABLE)) hid (
        .clk(clk), .reset(reset), .machine_reset(machine_reset),
        .data_in_strobe(hid_strobe), .data_in_start(mcu_start), .data_in(mcu_data), .data_out(hid_data),
        .osd_open(osd_open), .pad_mouse(pad_mouse),
        .sc_valid(sc_valid), .sc_data(sc_data), .sc_ready(sc_ready),
        .mouse_valid(mouse_valid), .mouse_btn(mouse_btn), .mouse_dx(mouse_dx), .mouse_dy(mouse_dy),
        .joy_seen(joy_seen), .joy0(joy0), .joy1(joy1));

    sd_card #(.CLK_DIV(CLK_DIV), .SIMULATE(SD_SIM)) card (
        .rstn(!reset), .clk(clk),
        .sdclk(sd_clk), .sdcmd(sd_cmd), .sddat(sd_dat),
`ifdef SDSPLIT
        .sdcmd_in(sd_cmd_in), .sddat_in(sd_dat_in),
`endif
        .data_strobe(sdc_strobe), .data_start(mcu_start), .data_in(mcu_data), .data_out(sdc_data),
        .irq(sdc_int), .iack(int_ack[3]),
        .image_size(image_size), .image_mounted(image_mounted),
        .rstart(sd_rstart), .wstart(sd_wstart), .rsector(sd_rsector),
        .rsrc(), .rbusy(sd_rbusy), .rdone(sd_rdone),
        .inbyte(sd_inbyte), .outen(sd_outen), .outaddr(sd_outaddr), .outbyte(sd_outbyte));
endmodule
