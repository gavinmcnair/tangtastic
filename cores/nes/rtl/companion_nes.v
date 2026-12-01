// The whole Pico side of the NES core: SPI receiver, system control, input,
// overlay and SD card. mcu_spi and sd_card are MiSTle's modules, used
// unchanged (from NanoMig); the others are this project's.
module companion_nes #(
    parameter CONFIG_FILE = "config.hex",
    parameter SD_CLK_DIV = 3'd0,        // about 10.8 MHz from 21.6 MHz
    parameter SD_SIMULATE = 0
) (
    input  wire       clk,
    input  wire       reset,

    input  wire       spi_csn,
    input  wire       spi_sck,
    input  wire       spi_mosi,
    output wire       spi_miso,
    output wire       spi_irqn,

    output wire       sd_clk,
    inout  wire       sd_cmd,
    inout  wire [3:0] sd_dat,

    input  wire [1:0] buttons,          // [1] S1: overlay, [0] S2

    // the core's own sector access (media.v), drives 0 and 1
    input  wire [1:0]  sd_rstart,
    input  wire [1:0]  sd_wstart,
    input  wire [31:0] sd_rsector,
    output wire        sd_rbusy,
    output wire        sd_rdone,
    output wire        sd_outen,
    output wire [8:0]  sd_outaddr,
    output wire [7:0]  sd_outbyte,
    input  wire [7:0]  sd_inbyte,
    output wire [7:0]  sd_image_mounted,
    output wire [63:0] sd_image_size,

    // input
    output wire [7:0] pad1,
    output wire [7:0] pad2,
    output wire [1:0] turbo1,
    output wire [1:0] turbo2,

    // settings
    output wire       set_reset,
    output wire       set_pal,
    output wire       set_turbo,
    output wire       set_autosave,
    output wire [1:0] set_volume,
    output wire       set_save_now,
    output wire [1:0] set_screen,

    // overlay
    output wire        osd_open,
    input  wire        osd_clk,
    input  wire [7:0]  osd_x,
    input  wire [7:0]  osd_y,
    output wire        osd_enable,
    output wire [14:0] osd_color,

    output wire       config_read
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

    wire set_swap_ab, set_pad_menu, menu_combo;

    hid_nes hid (
        .clk(clk), .reset(reset),
        .data_in_strobe(hid_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(hid_data),
        .osd_open(osd_open), .swap_ab(set_swap_ab),
        .pad1(pad1), .pad2(pad2), .turbo1(turbo1), .turbo2(turbo2),
        .menu_combo(menu_combo)
    );

    wire       sdc_int;
    wire [7:0] int_ack;

    sysctrl_nes #(.CONFIG_FILE(CONFIG_FILE)) sysctrl (
        .clk(clk), .reset(reset),
        .data_in_strobe(sys_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(sys_data),
        .int_out_n(spi_irqn),
        .int_in({4'b0000, sdc_int, 3'b000}), .int_ack(int_ack),
        // S1, or Select+Start on the first gamepad, opens the overlay
        .buttons({buttons[1] | (menu_combo & set_pad_menu), buttons[0]}),
        .set_reset(set_reset), .set_pal(set_pal), .set_swap_ab(set_swap_ab),
        .set_turbo(set_turbo), .set_pad_menu(set_pad_menu),
        .set_autosave(set_autosave), .set_volume(set_volume),
        .set_save_now(set_save_now), .set_screen(set_screen),
        .config_read(config_read)
    );

    osd_u8g2_xy osd (
        .clk(clk), .reset(reset),
        .data_in_strobe(osd_strobe), .data_in_start(start), .data_in(mcu_data),
        .visible(osd_open),
        .osd_clk(osd_clk), .x(osd_x), .y(osd_y),
        .enable(osd_enable), .color(osd_color)
    );

    wire [7:0] rstart = {6'd0, sd_rstart};
    wire [7:0] wstart = {6'd0, sd_wstart};

    sd_card #(
        .CLK_DIV(SD_CLK_DIV),
        .SIMULATE(SD_SIMULATE)          // 1 only in simulation: short start-up
    ) card (
        .rstn(!reset), .clk(clk),
        .sdclk(sd_clk), .sdcmd(sd_cmd), .sddat(sd_dat),
        .data_strobe(sdc_strobe), .data_start(start),
        .data_in(mcu_data), .data_out(sdc_data),
        .irq(sdc_int), .iack(int_ack[3]),
        .image_size(sd_image_size), .image_mounted(sd_image_mounted),
        .rstart(rstart), .wstart(wstart), .rsector(sd_rsector),
        .rsrc(), .rbusy(sd_rbusy), .rdone(sd_rdone),
        .inbyte(sd_inbyte), .outen(sd_outen), .outaddr(sd_outaddr),
        .outbyte(sd_outbyte)
    );
endmodule
