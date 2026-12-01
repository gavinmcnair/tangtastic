// The whole companion side of the Mega Drive core: SPI receiver, system
// control, input and SD card. SPDX-License-Identifier: GPL-3.0-or-later.
// mcu_spi and sd_card are MiSTle's modules (from NanoMig). The overlay (SPI
// target 2) lives with the video; its bytes are passed on.
module md_companion #(
    parameter CONFIG_FILE = "config.hex",
    parameter SD_CLK_DIV = 3'd0,     // 27 MHz / 2 = 13.5 MHz
    parameter SD_SIMULATE = 0
) (
    input  wire        clk,
    input  wire        reset,

    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // the core's own sector access
    input  wire [7:0]  sd_rstart,
    input  wire [7:0]  sd_wstart,
    input  wire [31:0] sd_rsector,
    output wire        sd_rbusy,
    output wire        sd_rdone,
    output wire        sd_pending,     // a request is held inside sd_card
    output wire        sd_outen,
    output wire [8:0]  sd_outaddr,
    output wire [7:0]  sd_outbyte,
    input  wire [7:0]  sd_inbyte,
    output wire [7:0]  sd_image_mounted,
    output wire [63:0] sd_image_size,

    // overlay bytes
    output wire        osd_strobe,
    output wire        mcu_start,
    output wire [7:0]  mcu_data,

    input  wire        release_pads,
    output wire [11:0] pad1,
    output wire [11:0] pad2,
    output wire [11:0] pad3,
    output wire [11:0] pad4,

    output wire        cfg_reset,
    output wire        cfg_button,
    output wire [1:0]  cfg_screen,
    output wire [1:0]  cfg_scanlines,
    output wire        cfg_blend,
    output wire [1:0]  cfg_volume,
    output wire [1:0]  cfg_players,
    output wire        cfg_six,
    output wire [1:0]  cfg_region,
    output wire        cfg_autosave,
    output wire        cfg_save_now,
    output wire        cfg_fm,
    output wire        cfg_psg,
    output wire        cfg_objhigh,

    output wire        config_read,
    output wire [1:0]  leds
);
    wire       sys_strobe, hid_strobe, sdc_strobe, start;
    wire [7:0] sys_data, hid_data, sdc_data;
    assign mcu_start = start;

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

    hid_md hid (
        .clk(clk), .reset(reset), .release_all(release_pads), .players(cfg_players),
        .data_in_strobe(hid_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(hid_data),
        .pad1(pad1), .pad2(pad2), .pad3(pad3), .pad4(pad4)
    );

    wire       sdc_int;
    wire [7:0] int_ack;

    sysctrl_md #(.CONFIG_FILE(CONFIG_FILE)) sysctrl (
        .clk(clk), .reset(reset),
        .data_in_strobe(sys_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(sys_data),
        .int_out_n(spi_irqn),
        .int_in({4'b0000, sdc_int, 3'b000}), .int_ack(int_ack),
        .leds(leds), .config_read(config_read),
        .cfg_reset(cfg_reset), .cfg_button(cfg_button), .cfg_screen(cfg_screen),
        .cfg_scanlines(cfg_scanlines), .cfg_blend(cfg_blend),
        .cfg_volume(cfg_volume), .cfg_players(cfg_players), .cfg_six(cfg_six),
        .cfg_region(cfg_region), .cfg_autosave(cfg_autosave),
        .cfg_save_now(cfg_save_now), .cfg_fm(cfg_fm), .cfg_psg(cfg_psg), .cfg_objhigh(cfg_objhigh)
    );

    // The card is shared: the firmware's file system and the core's two images
    // (cartridge and save file).
    sd_card #(.CLK_DIV(SD_CLK_DIV), .SIMULATE(SD_SIMULATE)) card (
        .rstn(!reset), .clk(clk),
        .sdclk(sd_clk), .sdcmd(sd_cmd), .sddat(sd_dat),
        .data_strobe(sdc_strobe), .data_start(start),
        .data_in(mcu_data), .data_out(sdc_data),
        .irq(sdc_int), .iack(int_ack[3]),
        .image_size(sd_image_size), .image_mounted(sd_image_mounted),
        .rstart(sd_rstart), .wstart(sd_wstart), .rsector(sd_rsector),
        .rsrc(), .rbusy(sd_rbusy), .rdone(sd_rdone), .core_pending(sd_pending),
        .inbyte(sd_inbyte), .outen(sd_outen), .outaddr(sd_outaddr),
        .outbyte(sd_outbyte)
    );
endmodule
