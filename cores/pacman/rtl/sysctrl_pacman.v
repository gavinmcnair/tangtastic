// System control target (SPI target 0) of the MiSTle companion protocol for
// the Pac-Man core. Written for this project: arcade/rtl/sysctrl_arcade.v (itself from
// sms/rtl/sysctrl_sms.v) with this core's settings, which follows MiSTeryNano's sysctrl.v and the Pico's
// sysctrl.c.
// SPDX-License-Identifier: GPL-3.0-only
//
// Byte timing: a strobe delivers each byte after the target byte. The first has
// data_in_start set and is the command. What is put in data_out on one strobe
// is returned to the Pico during the following byte.
module sysctrl_pacman #(
    parameter CONFIG_FILE  = "config.hex",
    parameter CONFIG_BYTES = 1024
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

    output reg  [1:0] leds,
    output reg        config_read,    // the Pico has read the core's config

    // settings from the on screen menu (ids are those of config.xml)
    output reg        cfg_reset,      // R: hold the machine in reset
    output reg        cfg_small,      // S: 1024x600 screen
    output reg        cfg_full,       // P: full height picture
    output reg  [1:0] cfg_monitor,    // O: normal, upside down, on its side
    output reg  [1:0] cfg_volume,     // A: 0 mute, 1 25%, 2 50%, 3 100%
    output reg  [1:0] cfg_lives,      // L: 1, 2, 3 or 5 lives
    output reg  [1:0] cfg_bonus,      // B: bonus life at 10000, 15000, 20000, never
    output reg  [1:0] cfg_coinage,    // C: 1c/1cr, 2c/1cr, 1c/2cr, free
    output reg        cfg_hard,       // D: difficulty
    output reg        cfg_names,      // G: ghost names
    output reg        cfg_cocktail    // K: cabinet
);
    localparam CMD_STATUS = 8'd0, CMD_LEDS = 8'd1, CMD_BUTTONS = 8'd3,
               CMD_SET = 8'd4, CMD_IRQ_CTRL = 8'd5, CMD_IRQ_SRC = 8'd6,
               CMD_CONFIG = 8'd8;

    // The XML (gzip compressed) the Pico reads to learn the core's name and
    // menu. Zero padded.
    reg [7:0] config_rom [0:CONFIG_BYTES-1];
    initial $readmemh(CONFIG_FILE, config_rom);

    reg [$clog2(CONFIG_BYTES)-1:0] rom_addr;
    reg [7:0] rom_data;
    always @(posedge clk) rom_data <= config_rom[rom_addr];

    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] id;
    reg       coldboot;       // set until the Pico has seen this fresh core
    reg       sys_int;

    assign int_out_n = !(int_in != 8'h00 || sys_int);

    always @(posedge clk) begin
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            id <= 8'h00;
            data_out <= 8'h00;
            int_ack <= 8'h00;
            leds <= 2'b00;
            coldboot <= 1'b1;
            sys_int <= 1'b1;      // announce the power-on
            config_read <= 1'b0;
            rom_addr <= 0;
            // defaults; the Pico sends the menu's values soon after start
            cfg_reset <= 1'b1;    // held until the Pico says otherwise
            cfg_small <= 1'b0;
            cfg_full <= 1'b0;
            cfg_monitor <= 2'd0;
            cfg_volume <= 2'd3;
            cfg_lives <= 2'd2;        // 3 lives
            cfg_bonus <= 2'd0;
            cfg_coinage <= 2'd0;
            cfg_hard <= 1'b0;
            cfg_names <= 1'b0;
            cfg_cocktail <= 1'b0;
        end else begin
            int_ack <= 8'h00;
            if (int_ack[0]) sys_int <= 1'b0;

            if (data_in_strobe) begin
                if (data_in_start) begin
                    command <= data_in;
                    state <= 4'd0;
                    rom_addr <= 0;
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
                        CMD_BUTTONS: ;                    // none wired: 0
                        CMD_SET: begin
                            if (state == 4'd0) id <= data_in;
                            if (state == 4'd1) begin
                                if (id == "R") cfg_reset <= data_in[1:0] != 2'd0;
                                if (id == "S") cfg_small <= data_in[0];
                                if (id == "P") cfg_full <= data_in[0];
                                if (id == "O") cfg_monitor <= data_in[1:0];
                                if (id == "A") cfg_volume <= data_in[1:0];
                                if (id == "L") cfg_lives <= data_in[1:0];
                                if (id == "B") cfg_bonus <= data_in[1:0];
                                if (id == "C") cfg_coinage <= data_in[1:0];
                                if (id == "D") cfg_hard <= data_in[0];
                                if (id == "G") cfg_names <= data_in[0];
                                if (id == "K") cfg_cocktail <= data_in[0];
                            end
                        end
                        CMD_IRQ_CTRL: begin
                            if (state == 4'd0) int_ack <= data_in;
                            data_out <= {int_in[7:1], sys_int};
                        end
                        CMD_IRQ_SRC: begin
                            data_out <= {7'd0, coldboot};
                            if (state == 4'd0) coldboot <= 1'b0;
                        end
                        CMD_CONFIG: begin
                            data_out <= rom_data;
                            rom_addr <= rom_addr + 1'b1;
                            config_read <= 1'b1;
                        end
                        default: ;                        // ignored
                    endcase
                end
            end
        end
    end
endmodule
