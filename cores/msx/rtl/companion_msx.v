// The whole Pico side of the MSX core: SPI receiver, system control, input
// (MiSTle hid.v from the upstream MSXnano, keyboard as a 128 bit USB-usage
// vector, two gamepads) and the SD card interface with its image mounts.
// The overlay (SPI target 2) is passed on to the video.
// mcu_spi and sd_card are MiSTle's modules, as used by sms/.
module companion_msx #(
    parameter CONFIG_FILE = "gen/config.hex",
    parameter SD_CLK_DIV = 3'd0,     // 27 MHz / (2 * (1 + 0)) = 13.5 MHz card clock
    parameter SD_SIMULATE = 0
) (
    input  wire        clk,
    input  wire        reset,           // power-on only: never the machine's reset

    input  wire        spi_csn,
    input  wire        spi_sck,
    input  wire        spi_mosi,
    output wire        spi_miso,
    output wire        spi_irqn,

    output wire        sd_clk,
    inout  wire        sd_cmd,
    inout  wire [3:0]  sd_dat,

    // the core's own sector access (image mounted in slot 0)
    input  wire [7:0]  sd_rstart,
    input  wire [7:0]  sd_wstart,
    input  wire [31:0] sd_rsector,
    output wire        sd_rbusy,
    output wire        sd_rdone,
    output wire        sd_pending,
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

    output wire [127:0] keyboard,
    output wire [7:0]   joystick0,
    output wire [7:0]   joystick1,

    output wire        cfg_reset,
    output wire [1:0]  cfg_volume,
    output wire        cfg_scan,
    output wire [1:0]  cfg_mapper,
    output wire [1:0]  cfg_mega,
    output wire [2:0]  cfg_cart,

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

    wire       sdc_int, hid_int;
    wire [7:0] int_ack;
    wire [7:0] joy0_console;
    wire [5:0] mouse_unused;

    hid hid_inst (
        .clk(clk), .reset(reset),
        .data_in_strobe(hid_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(hid_data),
        .db9_port(6'd0), .irq(hid_int), .iack(int_ack[1]),
        .mouse(mouse_unused), .keyboard(keyboard),
        .joystick0(joystick0), .joystick0_console(joy0_console),
        .joystick1(joystick1)
    );

    sysctrl_msx #(.CONFIG_FILE(CONFIG_FILE)) sysctrl (
        .clk(clk), .reset(reset),
        .data_in_strobe(sys_strobe), .data_in_start(start),
        .data_in(mcu_data), .data_out(sys_data),
        .int_out_n(spi_irqn),
        .int_in({4'b0000, sdc_int, 1'b0, hid_int, 1'b0}), .int_ack(int_ack),
        .leds(leds), .config_read(config_read),
        .cfg_reset(cfg_reset), .cfg_volume(cfg_volume), .cfg_scan(cfg_scan),
        .cfg_mapper(cfg_mapper), .cfg_mega(cfg_mega), .cfg_cart(cfg_cart)
    );

    // The card is shared: the Pico's file system and the core's disk image.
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
