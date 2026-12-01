// SPDX-License-Identifier: GPL-3.0-only
// System control target (SPI target 0) of the MiSTle companion protocol, with
// this core's settings. Based on loader/rtl/sysctrl_loader.v (this project),
// which follows MiSTeryNano's sysctrl.v and the Pico's sysctrl.c.
//
// Byte timing: a strobe delivers each byte after the target byte. The first has
// data_in_start set and is the command. What is put in data_out on one strobe
// is returned to the Pico during the following byte.
//
// The values are set by command 4 from the lists in config.xml; the reset
// values here equal the defaults given there.
module sysctrl_zx81 #(
    parameter CONFIG_FILE = "config.hex"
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

    input  wire [1:0] buttons,        // reported to the Pico; bit 1 = menu
    output reg  [1:0] leds,
    output reg        config_read,    // the Pico has read the core's config

    // settings
    output reg  [1:0] cfg_reset,      // R: anything but 0 holds the machine
    output reg        cfg_zx80,       // M
    output reg        cfg_ntsc,       // V
    output reg        cfg_hdmi50,     // H
    output reg  [1:0] cfg_screen,     // S
    output reg        cfg_inverse,    // I
    output reg        cfg_border,     // B
    output reg  [1:0] cfg_speed,      // T
    output reg  [1:0] cfg_mem,        // G
    output reg        cfg_lowram,     // L
    output reg  [1:0] cfg_chr128,     // C
    output reg        cfg_qs_off,     // Q
    output reg        cfg_chroma,     // K
    output reg  [1:0] cfg_joystick,   // J
    output reg        cfg_ghosting,   // Y
    output reg        cfg_autoload,   // A: 1 = on
    output reg        cfg_mono,       // U: 1 = one speaker signal on both sides
    output reg        reload_tape     // P: pulse when set to 1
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
    reg [1:0] buttons_seen;
    reg       buttons_irq_enable;

    assign int_out_n = !(int_in != 8'h00 || sys_int);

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
            buttons_seen <= 2'b00;
            buttons_irq_enable <= 1'b1;
            config_read <= 1'b0;
            rom_addr <= 12'd0;
            cfg_reset <= 2'd1;    // held until the Companion releases it
            cfg_zx80 <= 1'b0;
            cfg_ntsc <= 1'b0;
            cfg_hdmi50 <= 1'b0;
            cfg_screen <= 2'd0;
            cfg_inverse <= 1'b0;
            cfg_border <= 1'b0;
            cfg_speed <= 2'd0;
            cfg_mem <= 2'd0;
            cfg_lowram <= 1'b0;
            cfg_chr128 <= 2'd0;
            cfg_qs_off <= 1'b0;
            cfg_chroma <= 1'b0;
            cfg_joystick <= 2'd0;
            cfg_ghosting <= 1'b0;
            cfg_autoload <= 1'b1;
            cfg_mono <= 1'b0;
            reload_tape <= 1'b0;
        end else begin
            int_ack <= 8'h00;
            reload_tape <= 1'b0;
            if (int_ack[0]) sys_int <= 1'b0;

            buttons_seen <= buttons;
            if (buttons_irq_enable && buttons != buttons_seen) begin
                sys_int <= 1'b1;
                buttons_irq_enable <= 1'b0;   // until the Pico has read them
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
                            data_out <= {6'd0, buttons};
                            buttons_irq_enable <= 1'b1;
                        end
                        CMD_SET: begin
                            if (state == 4'd0) id <= data_in;
                            if (state == 4'd1)
                                case (id)
                                    "R": cfg_reset <= data_in[1:0];
                                    "M": cfg_zx80 <= data_in[0];
                                    "V": cfg_ntsc <= data_in[0];
                                    "H": cfg_hdmi50 <= data_in[0];
                                    "S": cfg_screen <= data_in[1:0];
                                    "I": cfg_inverse <= data_in[0];
                                    "B": cfg_border <= data_in[0];
                                    "T": cfg_speed <= data_in[1:0];
                                    "G": cfg_mem <= data_in[1:0];
                                    "L": cfg_lowram <= data_in[0];
                                    "C": cfg_chr128 <= data_in[1:0];
                                    "Q": cfg_qs_off <= data_in[0];
                                    "K": cfg_chroma <= data_in[0];
                                    "J": cfg_joystick <= data_in[1:0];
                                    "Y": cfg_ghosting <= data_in[0];
                                    "A": cfg_autoload <= data_in[0];
                                    "U": cfg_mono <= data_in[0];
                                    "P": reload_tape <= data_in[0];
                                    default: ;
                                endcase
                        end
                        CMD_IRQ_CTRL: begin
                            if (state == 4'd0) int_ack <= data_in;
                            data_out <= {int_in[7:1], sys_int};
                        end
                        CMD_IRQ_SRC: begin
                            // bit 0 cold boot, bit 2 the buttons changed
                            data_out <= {5'd0, !buttons_irq_enable, 1'b0, coldboot};
                            if (state == 4'd0) coldboot <= 1'b0;
                        end
                        CMD_PORT: ;                       // no serial ports
                        CMD_CONFIG: begin
                            data_out <= rom_data;
                            rom_addr <= rom_addr + 12'd1;
                            config_read <= 1'b1;
                        end
                        default: ;                        // ignored
                    endcase
                end
            end
        end
    end
endmodule
