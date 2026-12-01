// The whole Pico side of the core: SPI receiver, system control, input and SD
// card. The overlay (SPI target 2) lives with the video; its bytes are passed
// on. mcu_spi and sd_card are MiSTle's modules, used unchanged.
module companion_sms #(
    parameter CONFIG_FILE = "config.hex",
    parameter SD_CLK_DIV = 3'd1,     // 64.8 MHz / (2 * (1 + 1)) = 16.2 MHz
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
    output wire [6:0]  pad1,
    output wire [6:0]  pad2,

    output wire        cfg_reset,
    output wire [1:0]  cfg_mode,
    output wire        cfg_japan,
    output wire        cfg_fm,
    output wire [1:0]  cfg_volume,
    output wire        cfg_swap,
    output wire [1:0]  cfg_zoom,
    output wire        cfg_save_now,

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

    hid_sms hid (
        .clk(clk), .reset(reset), .release_pads(release_pads),
        .data_in_strobe(hid_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(hid_data),
        .pad1(pad1), .pad2(pad2)
    );

    wire       sdc_int;
    wire [7:0] int_ack;

    sysctrl_sms #(.CONFIG_FILE(CONFIG_FILE)) sysctrl (
        .clk(clk), .reset(reset),
        .data_in_strobe(sys_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(sys_data),
        .int_out_n(spi_irqn),
        .int_in({4'b0000, sdc_int, 3'b000}), .int_ack(int_ack),
        .leds(leds), .config_read(config_read),
        .cfg_reset(cfg_reset), .cfg_mode(cfg_mode), .cfg_japan(cfg_japan),
        .cfg_fm(cfg_fm), .cfg_volume(cfg_volume), .cfg_swap(cfg_swap), .cfg_zoom(cfg_zoom),
        .cfg_save_now(cfg_save_now)
    );

    // The card is shared: the Pico's file system and the core's two images
    // (cartridge and save RAM).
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
