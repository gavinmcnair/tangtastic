// The whole Pico side of the core: SPI receiver, system control, input and SD
// card. The overlay (SPI target 2) lives with the video; its bytes are passed on.
// mcu_spi and sd_card are MiSTle's modules, used unchanged from refs/.
module companion #(
    parameter CONFIG_FILE = "gen/config.hex"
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

    output wire [8:0] buttons,      // {keys, numbers, capitals, back, select, up, down, left, right}

    // the core's own sector access, see sd_client.v
    input  wire [7:0]  sd_rstart,
    input  wire [7:0]  sd_wstart,
    input  wire [31:0] sd_rsector,
    output wire        sd_rbusy,
    output wire        sd_rdone,
    output wire        sd_outen,
    output wire [8:0]  sd_outaddr,
    output wire [7:0]  sd_outbyte,
    input  wire [7:0]  sd_inbyte,
    output wire [7:0]  sd_image_mounted,
    output wire [63:0] sd_image_size,

    output wire       osd_strobe,
    output wire       mcu_start,
    output wire [7:0] mcu_data,

    output wire       config_read,
    output wire [1:0] leds,

    // the menu's music (music_player.v): SPI target 4 and the card
    output wire        aud_strobe,
    input  wire [7:0]  aud_data,
    input  wire        a_start,
    input  wire [31:0] a_sector,
    output wire        a_taken,
    output wire        a_done,
    output wire        a_error,
    output wire        a_outen,

    // V, F3..F6, shoulders and Start: {show, off/on, pause, next, previous}
    output wire [6:0]  music_keys
);
    wire       sys_strobe, hid_strobe, sdc_strobe, start;
    wire [7:0] sys_data, hid_data, sdc_data;
    assign mcu_start = start;

    mcu_spi_audio mcu (
        .clk(clk), .reset(reset),
        .spi_io_ss(spi_csn), .spi_io_clk(spi_sck),
        .spi_io_din(spi_mosi), .spi_io_dout(spi_miso),
        .mcu_sys_strobe(sys_strobe), .mcu_hid_strobe(hid_strobe),
        .mcu_osd_strobe(osd_strobe), .mcu_sdc_strobe(sdc_strobe),
        .mcu_start(start), .mcu_dout(mcu_data),
        .mcu_sys_din(sys_data), .mcu_hid_din(hid_data),
        .mcu_osd_din(8'h00),    .mcu_sdc_din(sdc_data),
        .mcu_aud_strobe(aud_strobe), .mcu_aud_din(aud_data)
    );

    hid_loader hid (
        .clk(clk), .reset(reset),
        .data_in_strobe(hid_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(hid_data), .buttons(buttons),
        .music_keys(music_keys)
    );

    wire       sdc_int;
    wire [7:0] int_ack;

    sysctrl_loader #(.CONFIG_FILE(CONFIG_FILE)) sysctrl (
        .clk(clk), .reset(reset),
        .data_in_strobe(sys_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(sys_data),
        .int_out_n(spi_irqn),
        .int_in({4'b0000, sdc_int, 3'b000}), .int_ack(int_ack),
        .leds(leds), .config_read(config_read)
    );

    // The card is shared: the Pico's file system and the core's own file.
    sd_card_audio #(.CLK_DIV(3'd2)) card (   // about 12 MHz card clock from 74.25 MHz
        .rstn(!reset), .clk(clk),
        .sdclk(sd_clk), .sdcmd(sd_cmd), .sddat(sd_dat),
        .data_strobe(sdc_strobe), .data_start(start),
        .data_in(mcu_data), .data_out(sdc_data),
        .irq(sdc_int), .iack(int_ack[3]),
        .image_size(sd_image_size), .image_mounted(sd_image_mounted),
        .rstart(sd_rstart), .wstart(sd_wstart), .rsector(sd_rsector),
        .rsrc(), .rbusy(sd_rbusy), .rdone(sd_rdone),
        .a_start(a_start), .a_sector(a_sector), .a_taken(a_taken),
        .a_done(a_done), .a_error(a_error), .a_outen(a_outen),
        .inbyte(sd_inbyte), .outen(sd_outen), .outaddr(sd_outaddr),
        .outbyte(sd_outbyte)
    );
endmodule
