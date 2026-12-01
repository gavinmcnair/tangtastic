// SPDX-License-Identifier: GPL-3.0-or-later
//
// The whole Pico side of the core on clk_sys: SPI receiver, system control,
// input, SD card and the cartridge loader. The overlay (SPI target 2) is drawn
// on the pixel clock: its bytes leave here with a toggle the pixel side
// follows. mcu_spi and sd_card are MiSTle's modules, used unchanged.
`default_nettype none

module companion_pce #(
    parameter CONFIG_FILE = "config.hex",
    // 43.2 MHz / 4 = 10.8 MHz card clock, the NES core's rate. The faster
    // setting (21.6 MHz) is above anything run on this board and would save
    // only a fraction of a second on the largest game.
    parameter [2:0] SD_CLK_DIV = 3'd1,
    parameter SD_SIMULATE = 0,
    parameter integer SETTLE_BITS = 16
) (
    input  wire        clk,
    input  wire        reset,           // power-on only

    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // overlay bytes: stable from one change of osd_toggle to the next
    output reg         osd_toggle,
    output reg         osd_first,
    output reg  [7:0]  osd_byte,

    // SDRAM write port for the cartridge
    input  wire        mem_ready,
    output wire [19:0] w_addr,
    output wire [31:0] w_din,
    output wire [3:0]  w_dqm,
    output wire        w_req,
    input  wire        w_ack,

    output wire        loading,
    output wire        loaded,
    output wire        load_done,
    output wire [7:0]  rom_sz,
    output wire        rom_flip,

    output wire [11:0] pad1,
    output wire [11:0] pad2,

    output wire        cfg_reset,
    output wire [1:0]  cfg_pad,
    output wire        cfg_overscan,
    output wire        cfg_border,
    output wire        cfg_raw,
    output wire        cfg_scanlines,

    output wire        config_read,
    output reg         osd_visible
);
    wire       sys_strobe, hid_strobe, osd_strobe, sdc_strobe, start;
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

    // overlay: pass the bytes on, and remember whether it is showing
    reg osd_enable_cmd;
    always @(posedge clk) begin
        if (reset) begin
            osd_toggle <= 1'b0;
            osd_first <= 1'b0;
            osd_byte <= 8'd0;
            osd_enable_cmd <= 1'b0;
            osd_visible <= 1'b0;
        end else if (osd_strobe) begin
            osd_toggle <= ~osd_toggle;
            osd_first <= start;
            osd_byte <= mcu_data;
            if (start)
                osd_enable_cmd <= mcu_data == 8'd1;
            else if (osd_enable_cmd) begin
                osd_visible <= mcu_data[0];
                osd_enable_cmd <= 1'b0;
            end
        end
    end
    reg osd_visible_d;
    always @(posedge clk) osd_visible_d <= osd_visible;
    wire osd_opened = osd_visible && !osd_visible_d;

    hid_pce hid (
        .clk(clk), .reset(reset), .release_all(osd_opened),
        .forget(cfg_reset || loading),
        .data_in_strobe(hid_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(hid_data),
        .pad1(pad1), .pad2(pad2)
    );

    wire       sdc_int;
    wire [7:0] int_ack;

    sysctrl_pce #(.CONFIG_FILE(CONFIG_FILE)) sysctrl (
        .clk(clk), .reset(reset),
        .data_in_strobe(sys_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(sys_data),
        .int_out_n(spi_irqn),
        .int_in({4'b0000, sdc_int, 3'b000}), .int_ack(int_ack),
        .config_read(config_read),
        .cfg_reset(cfg_reset), .cfg_pad(cfg_pad), .cfg_overscan(cfg_overscan),
        .cfg_border(cfg_border), .cfg_raw(cfg_raw),
        .cfg_scanlines(cfg_scanlines)
    );

    wire        rstart, rbusy, rdone, outen;
    wire [31:0] rsector;
    wire [8:0]  outaddr;
    wire [7:0]  outbyte;
    wire [7:0]  image_mounted;
    wire [63:0] image_size;

    // The card is shared: the Pico's file system and the cartridge in slot 0.
    sd_card #(.CLK_DIV(SD_CLK_DIV), .SIMULATE(SD_SIMULATE)) card (
        .rstn(!reset), .clk(clk),
        .sdclk(sd_clk), .sdcmd(sd_cmd), .sddat(sd_dat),
        .data_strobe(sdc_strobe), .data_start(start),
        .data_in(mcu_data), .data_out(sdc_data),
        .irq(sdc_int), .iack(int_ack[3]),
        .image_size(image_size), .image_mounted(image_mounted),
        .rstart({7'd0, rstart}), .wstart(8'd0), .rsector(rsector),
        .rsrc(), .rbusy(rbusy), .rdone(rdone),
        .inbyte(8'h00), .outen(outen), .outaddr(outaddr),
        .outbyte(outbyte)
    );

    cart_loader #(.SETTLE_BITS(SETTLE_BITS)) cart (
        .clk(clk), .reset(reset),
        .mounted(image_mounted[0]), .image_size(image_size),
        .sd_rstart(rstart), .sd_rsector(rsector), .sd_rbusy(rbusy),
        .sd_rdone(rdone), .sd_outen(outen), .sd_outaddr(outaddr),
        .sd_outbyte(outbyte),
        .mem_ready(mem_ready), .w_addr(w_addr), .w_din(w_din), .w_dqm(w_dqm),
        .w_req(w_req), .w_ack(w_ack),
        .loading(loading), .loaded(loaded), .done(load_done),
        .rom_sz(rom_sz), .rom_flip(rom_flip)
    );
endmodule
`default_nettype wire
