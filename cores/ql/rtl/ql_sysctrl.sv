// System control target (SPI target 0) for the QL core: the command set of
// MiSTeryNano's sysctrl.v as this project's cores answer it (grown from
// uzebox/rtl/sysctrl_uze.v), with the settings of config/ql.xml.
// SPDX-License-Identifier: GPL-3.0-only
//
// Byte timing: a strobe delivers each byte after the target byte. The first has
// data_in_start set and is the command. What is put in data_out on one strobe
// is returned during the following byte.
module ql_sysctrl #(
    parameter CONFIG_FILE  = "../gen/config.hex",
    parameter CONFIG_BYTES = 2048
) (
    input  wire       clk,
    input  wire       reset,

    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,

    output wire       int_out_n,      // low = something pending
    input  wire [7:0] int_in,         // bit 3: SD card
    output reg  [7:0] int_ack,

    output reg        config_read,    // the config has been read

    // settings from the on screen menu
    output reg        cfg_reset,      // R: hold the QL in reset
    output reg  [2:0] cfg_video,      // A: 0-2 50 Hz, 3-5 60 Hz
    output reg        cfg_small,      // Z: picture for a 1024x600 screen
    output reg  [1:0] cfg_ram,        // M: 128, 640, 896 KiB
    output reg  [1:0] cfg_speed,      // C: QL, 16 MHz, 24 MHz
    output reg        cfg_turbo,      // T: fast Microdrive
    output reg        cfg_azerty,     // H: the keyboard in use
    output reg        cfg_french,     // K: the ROM's keyboard
    output reg        cfg_joy_swap,   // J: first pad is CTL2
    output reg        cfg_pause       // P
);
    localparam CMD_STATUS = 8'd0, CMD_BUTTONS = 8'd3, CMD_SET = 8'd4,
               CMD_IRQ_CTRL = 8'd5, CMD_IRQ_SRC = 8'd6, CMD_CONFIG = 8'd8;

    // The XML (gzip compressed) naming the core and its menu. Zero padded.
    reg [7:0] config_rom [0:CONFIG_BYTES-1];
    initial $readmemh(CONFIG_FILE, config_rom);

    reg [$clog2(CONFIG_BYTES)-1:0] rom_addr;
    reg [7:0] rom_data;
    always @(posedge clk) rom_data <= config_rom[rom_addr];

    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] id;
    reg       coldboot;       // set until a fresh core has been noticed
    reg       sys_int;

    assign int_out_n = !(int_in != 8'h00 || sys_int);

    always @(posedge clk) begin
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            id <= 8'h00;
            data_out <= 8'h00;
            int_ack <= 8'h00;
            coldboot <= 1'b1;
            sys_int <= 1'b1;      // announce the power-on
            config_read <= 1'b0;
            rom_addr <= 0;
            // defaults, as in the XML; the menu's values arrive after start
            cfg_reset <= 1'b1;
            cfg_video <= 3'd3;
            cfg_small <= 1'b0;
            cfg_ram <= 2'd1;
            cfg_speed <= 2'd0;
            cfg_turbo <= 1'b0;
            cfg_azerty <= 1'b0;
            cfg_french <= 1'b0;
            cfg_joy_swap <= 1'b0;
            cfg_pause <= 1'b0;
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
                        CMD_BUTTONS: ;                    // none wired: 0
                        CMD_SET: begin
                            if (state == 4'd0) id <= data_in;
                            if (state == 4'd1) begin
                                if (id == "R") cfg_reset <= data_in[1:0] != 2'd0;
                                if (id == "A") cfg_video <= data_in[2:0];
                                if (id == "Z") cfg_small <= data_in[0];
                                if (id == "M") cfg_ram <= data_in[1:0];
                                if (id == "C") cfg_speed <= data_in[1:0];
                                if (id == "T") cfg_turbo <= data_in[0];
                                if (id == "H") cfg_azerty <= data_in[0];
                                if (id == "K") cfg_french <= data_in[0];
                                if (id == "J") cfg_joy_swap <= data_in[0];
                                if (id == "P") cfg_pause <= data_in[0];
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
