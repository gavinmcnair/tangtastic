// SPDX-License-Identifier: GPL-3.0-or-later
//
// System control target (SPI target 0) of the MiSTle companion protocol for
// the PC Engine core. Written for this project following the command set in
// MiSTeryNano's sysctrl.v and the Pico's sysctrl.c, and grown from
// loader/rtl/sysctrl_loader.v.
//
// Byte timing: a strobe delivers each byte after the target byte. The first has
// data_in_start set and is the command. What is put in data_out on one strobe
// is returned to the Pico during the following byte.
`default_nettype none

module sysctrl_pce #(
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

    output reg        config_read,    // the Pico has read the core's config

    // settings from the on screen menu (ids are those of config.xml)
    output reg        cfg_reset,      // R: hold the console in reset
    output reg  [1:0] cfg_pad,        // F: 0 two buttons, 1 turbo, 2 six buttons
    output reg        cfg_overscan,   // A: show all 242 lines
    output reg        cfg_border,     // C: 1 = black border
    output reg        cfg_raw,        // P: 1 = raw RGB colours
    output reg        cfg_scanlines   // S: CRT-Lite scanlines
);
    localparam CMD_STATUS = 8'd0, CMD_SET = 8'd4, CMD_IRQ_CTRL = 8'd5,
               CMD_IRQ_SRC = 8'd6, CMD_CONFIG = 8'd8;

    // The XML (gzip compressed) the Pico reads to learn the core's name and
    // menu. Zero padded. No block RAM is left for it: it is a ROM in logic.
    reg [7:0] config_rom [0:CONFIG_BYTES-1] /* synthesis syn_romstyle = "distributed_rom" */;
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
            coldboot <= 1'b1;
            sys_int <= 1'b1;      // announce the power-on
            config_read <= 1'b0;
            rom_addr <= 0;
            // defaults; the Pico sends the menu's values soon after start.
            // The console stays in reset until then.
            cfg_reset <= 1'b1;
            cfg_pad <= 2'd0;
            cfg_overscan <= 1'b0;
            cfg_border <= 1'b0;
            cfg_raw <= 1'b0;
            cfg_scanlines <= 1'b0;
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
                        CMD_SET: begin
                            if (state == 4'd0) id <= data_in;
                            if (state == 4'd1) begin
                                if (id == "R") cfg_reset <= data_in[1:0] != 2'd0;
                                if (id == "F") cfg_pad <= data_in[1:0];
                                if (id == "A") cfg_overscan <= data_in[0];
                                if (id == "C") cfg_border <= data_in[0];
                                if (id == "P") cfg_raw <= data_in[0];
                                if (id == "S") cfg_scanlines <= data_in[0];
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
                        default: ;                // LEDs, buttons, port: none
                    endcase
                end
            end
        end
    end
endmodule
`default_nettype wire
