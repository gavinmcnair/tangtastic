// System control target (SPI target 0) of the MiSTle FPGA Companion protocol
// for the BBC Micro core. Written for this project from the command set in the
// protocol description (FPGA-Companion SPI.md) and the Pico's sysctrl.c; the
// structure follows loader/rtl/sysctrl_loader.v of this project.
//
// A strobe delivers each byte after the target byte; the first has
// data_in_start set and is the command. What is put in data_out on one strobe
// is returned to the Pico during the following byte.
//
// Values set by the menu (command 4: id, value), see config.xml:
//   R reset (1 held in hard reset, 0 run)   B BREAK key (1 held)
//   S boot the disk (written 1: Shift-Break) P read the ROMs again (written 1)
//   A auto boot at start   J joystick mode  W swap joysticks
//   K disk format          O write protect  C second processor
//   V volume               D video/audio mode
//   N sound (Original, Clean, Wide, Hollow, Echo, Bass)
`default_nettype none
module bbc_sysctrl #(
    parameter CONFIG_FILE = "../gen/config.hex",
    // clocks after power on in which a Companion has to write R before the
    // machine starts on its own (5 s at 48 MHz)
    parameter [31:0] RUN_TIMEOUT = 32'd240_000_000
) (
    input  wire       clk,
    input  wire       reset,

    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,

    output wire       int_out_n,      // to the Pico, low = something pending
    input  wire [7:0] int_in,         // bit 3: SD card
    output reg  [7:0] int_ack,

    input  wire [1:0] buttons,        // board buttons S1, S2 (high = pressed)

    output reg  [1:0] leds,
    output reg        config_read,    // the Pico has read the core's config

    output reg        val_reset,
    output reg        val_break,
    output reg        val_boot_pulse,     // one clock
    output reg        val_reload_pulse,   // one clock
    output reg        val_autoboot,
    output reg  [1:0] val_joy_mode,       // 0 digital, 1 analogue, 2 keys
    output reg        val_joy_swap,
    output reg  [1:0] val_disk_format,    // 0 auto, 1 SSD, 2 DSD
    output reg        val_write_protect,
    output reg        val_copro,
    output reg  [2:0] val_volume,         // 0 mute .. 4 maximum
    output reg  [1:0] val_video,          // 0 auto, 1 4:3, 2 16:9, 3 DVI (silent)
    output reg  [2:0] val_sound           // 0 original .. 5 bass
);
    localparam CMD_STATUS = 8'd0, CMD_LEDS = 8'd1, CMD_BUTTONS = 8'd3,
               CMD_SET = 8'd4, CMD_IRQ_CTRL = 8'd5, CMD_IRQ_SRC = 8'd6,
               CMD_PORT = 8'd7, CMD_CONFIG = 8'd8;

    // the XML the Pico reads to learn the core's name and menu, zero padded
    reg [7:0] config_rom [0:4095];
    initial $readmemh(CONFIG_FILE, config_rom);

    reg [11:0] rom_addr;
    reg [7:0]  rom_data;
    always @(posedge clk) rom_data <= config_rom[rom_addr];

    reg [7:0] command;
    reg [7:0] id;
    reg [3:0] state;
    reg       coldboot;       // set until the Pico has seen this fresh core
    reg       sys_int;

    reg [31:0] timeout;       // 0: expired or cancelled

    // board buttons: synchronised, and an interrupt when they change
    reg [1:0] buttons_a, buttons_s, buttons_seen;
    reg       buttons_irq_enable, buttons_pending;
    reg [19:0] debounce;

    assign int_out_n = !(int_in != 8'h00 || sys_int);

    always @(posedge clk) begin
        buttons_a <= buttons;
        buttons_s <= buttons_a;
    end

    always @(posedge clk) begin
        if (reset) begin
            command <= 8'hff;
            id <= 8'h00;
            state <= 4'd0;
            data_out <= 8'h00;
            int_ack <= 8'h00;
            leds <= 2'b00;
            coldboot <= 1'b1;
            sys_int <= 1'b1;      // announce the power-on
            config_read <= 1'b0;
            rom_addr <= 12'd0;
            timeout <= RUN_TIMEOUT;
            buttons_seen <= 2'b00;
            buttons_irq_enable <= 1'b1;
            buttons_pending <= 1'b0;
            debounce <= 20'd0;
            val_reset <= 1'b1;    // held until the Companion says run
            val_break <= 1'b0;
            val_boot_pulse <= 1'b0;
            val_reload_pulse <= 1'b0;
            val_autoboot <= 1'b1;
            val_joy_mode <= 2'd0;
            val_joy_swap <= 1'b0;
            val_disk_format <= 2'd0;
            val_write_protect <= 1'b0;
            val_copro <= 1'b0;
            val_volume <= 3'd3;
            val_video <= 2'd0;
            val_sound <= 3'd0;
        end else begin
            int_ack <= 8'h00;
            val_boot_pulse <= 1'b0;
            val_reload_pulse <= 1'b0;
            if (int_ack[0]) sys_int <= 1'b0;

            if (timeout != 32'd0) begin
                timeout <= timeout - 32'd1;
                if (timeout == 32'd1) val_reset <= 1'b0;
            end

            // a button change, once it has held still for a while
            if (debounce != 20'd0)
                debounce <= debounce - 20'd1;
            else if (buttons_irq_enable && buttons_s != buttons_seen) begin
                buttons_seen <= buttons_s;
                buttons_pending <= 1'b1;
                buttons_irq_enable <= 1'b0;
                sys_int <= 1'b1;
                debounce <= 20'hfffff;
            end

            if (data_in_strobe) begin
                if (data_in_start) begin
                    command <= data_in;
                    state <= 4'd0;
                    rom_addr <= 12'd0;
                    data_out <= 8'h00;
                end else begin
                    if (state != 4'd15) state <= state + 4'd1;
                    data_out <= 8'h00;
                    case (command)
                        CMD_STATUS: begin
                            // magic bytes, then core id 0 (generic core)
                            if (state == 4'd0) data_out <= 8'h5c;
                            if (state == 4'd1) data_out <= 8'h42;
                        end
                        CMD_LEDS:
                            if (state == 4'd0) leds <= data_in[1:0];
                        CMD_BUTTONS: begin
                            data_out <= {6'd0, buttons_s};
                            buttons_seen <= buttons_s;
                            buttons_irq_enable <= 1'b1;
                            buttons_pending <= 1'b0;
                        end
                        CMD_SET: begin
                            if (state == 4'd0) id <= data_in;
                            if (state == 4'd1) case (id)
                                "R": begin
                                    val_reset <= data_in[0];
                                    timeout <= 32'd0;
                                end
                                "B": val_break <= data_in[0];
                                "S": val_boot_pulse <= data_in[0];
                                "P": val_reload_pulse <= data_in[0];
                                "A": val_autoboot <= data_in[0];
                                "J": val_joy_mode <= data_in[1:0];
                                "W": val_joy_swap <= data_in[0];
                                "K": val_disk_format <= data_in[1:0];
                                "O": val_write_protect <= data_in[0];
                                "C": val_copro <= data_in[0];
                                "V": val_volume <= data_in[2:0];
                                "D": val_video <= data_in[1:0];
                                "N": val_sound <= data_in[2:0];
                                default: ;
                            endcase
                        end
                        CMD_IRQ_CTRL: begin
                            if (state == 4'd0) int_ack <= data_in;
                            data_out <= {int_in[7:1], sys_int};
                        end
                        CMD_IRQ_SRC: begin
                            // bit 0 cold boot, bit 2 button change
                            data_out <= {5'd0, buttons_pending, 1'b0, coldboot};
                            if (state == 4'd0) coldboot <= 1'b0;
                        end
                        CMD_PORT: ;                       // no serial ports
                        CMD_CONFIG: begin
                            data_out <= rom_data;
                            if (rom_addr != 12'hfff) rom_addr <= rom_addr + 12'd1;
                            config_read <= 1'b1;
                        end
                        default: ;                        // ignored
                    endcase
                end
            end
        end
    end
endmodule
`default_nettype wire
