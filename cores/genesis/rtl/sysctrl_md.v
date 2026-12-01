// System control target (SPI target 0) of the MiSTle companion protocol for the
// Mega Drive core. SPDX-License-Identifier: GPL-3.0-or-later
// Written for this project following the command set in MiSTeryNano's
// sysctrl.v and the firmware's sysctrl.c (derived from sysctrl_sms.v).
//
// Byte timing: a strobe delivers each byte after the target byte. The first has
// data_in_start set and is the command. What is put in data_out on one strobe
// is returned during the following byte.
module sysctrl_md #(
    parameter CONFIG_FILE  = "config.hex",
    parameter CONFIG_BYTES = 1024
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

    output reg  [1:0] leds,
    output reg        config_read,    // the core's config has been read

    // settings from the on screen menu (ids are those of config.xml)
    output reg        cfg_reset,      // R: hold the console in reset
    output reg        cfg_button,     // X: the console's reset button
    output reg  [1:0] cfg_screen,     // Z: 0 1280x720, 1 1024x768, 2 1024x600
    output reg  [1:0] cfg_scanlines,  // L
    output reg        cfg_blend,      // B
    output reg  [1:0] cfg_volume,     // V: 0 100%, 1 50%, 2 25%, 3 mute
    output reg  [1:0] cfg_players,    // P: 0 any pad is player 1, 1 two, 2 four
    output reg        cfg_six,        // T: six button pads
    output reg  [1:0] cfg_region,     // G: 0 auto, 1 USA, 2 Europe, 3 Japan
    output reg        cfg_autosave,   // A
    output reg        cfg_save_now,   // S: a rising edge writes save RAM out
    output reg        cfg_fm,         // F: YM2612 on
    output reg        cfg_psg,        // Q: PSG on
    output reg        cfg_objhigh     // O: 1 = 80 sprites per frame / 20 a line (no flicker)
);
    localparam CMD_STATUS = 8'd0, CMD_LEDS = 8'd1, CMD_BUTTONS = 8'd3,
               CMD_SET = 8'd4, CMD_IRQ_CTRL = 8'd5, CMD_IRQ_SRC = 8'd6,
               CMD_CONFIG = 8'd8;

    // The XML (gzip compressed) which tells the core's name and menu. Zero
    // padded.
    reg [7:0] config_rom [0:CONFIG_BYTES-1];
    initial $readmemh(CONFIG_FILE, config_rom);

    reg [$clog2(CONFIG_BYTES)-1:0] rom_addr;
    reg [7:0] rom_data;
    always @(posedge clk) rom_data <= config_rom[rom_addr];

    reg [3:0] command;
    reg       cmd_valid;
    reg [1:0] state;
    reg [7:0] id;
    reg       coldboot;       // set until this fresh core has been noticed
    reg       sys_int;

    assign int_out_n = !(int_in != 8'h00 || sys_int);

    always @(posedge clk) begin
        if (reset) begin
            command <= 4'd0;
            cmd_valid <= 1'b0;
            state <= 2'd0;
            id <= 8'h00;
            data_out <= 8'h00;
            int_ack <= 8'h00;
            leds <= 2'b00;
            coldboot <= 1'b1;
            sys_int <= 1'b1;      // announce the power-on
            config_read <= 1'b0;
            rom_addr <= 0;
            // defaults as in config.xml; the menu's values are sent soon after
            cfg_reset <= 1'b1;
            cfg_button <= 1'b0;
            cfg_screen <= 2'd0;
            cfg_scanlines <= 2'd0;
            cfg_blend <= 1'b0;
            cfg_volume <= 2'd0;
            cfg_players <= 2'd0;
            cfg_six <= 1'b0;
            cfg_region <= 2'd0;
            cfg_autosave <= 1'b1;
            cfg_save_now <= 1'b0;
            cfg_fm <= 1'b1;
            cfg_psg <= 1'b1;
            cfg_objhigh <= 1'b0;
        end else begin
            int_ack <= 8'h00;
            if (int_ack[0]) sys_int <= 1'b0;

            if (data_in_strobe) begin
                data_out <= 8'h00;
                if (data_in_start) begin
                    command <= data_in[3:0];
                    cmd_valid <= data_in[7:4] == 4'd0;
                    state <= 2'd0;
                    rom_addr <= 0;
                end else begin
                    if (state != 2'd3) state <= state + 2'd1;
                    if (cmd_valid) case (command)
                        CMD_STATUS[3:0]: begin
                            // magic bytes, then core id 0 (generic core)
                            if (state == 2'd0) data_out <= 8'h5c;
                            if (state == 2'd1) data_out <= 8'h42;
                        end
                        CMD_LEDS[3:0]:
                            if (state == 2'd0) leds <= data_in[1:0];
                        CMD_SET[3:0]: begin
                            if (state == 2'd0) id <= data_in;
                            if (state == 2'd1) begin
                                if (id == "R") cfg_reset <= data_in[1:0] != 2'd0;
                                if (id == "X") cfg_button <= data_in[0];
                                if (id == "Z") cfg_screen <= data_in[1:0];
                                if (id == "L") cfg_scanlines <= data_in[1:0];
                                if (id == "B") cfg_blend <= data_in[0];
                                if (id == "V") cfg_volume <= data_in[1:0];
                                if (id == "P") cfg_players <= data_in[1:0];
                                if (id == "T") cfg_six <= data_in[0];
                                if (id == "G") cfg_region <= data_in[1:0];
                                if (id == "A") cfg_autosave <= data_in[0];
                                if (id == "S") cfg_save_now <= data_in[0];
                                if (id == "F") cfg_fm <= data_in[0];
                                if (id == "Q") cfg_psg <= data_in[0];
                                if (id == "O") cfg_objhigh <= data_in[0];
                            end
                        end
                        CMD_IRQ_CTRL[3:0]: begin
                            if (state == 2'd0) int_ack <= data_in;
                            data_out <= {int_in[7:1], sys_int};
                        end
                        CMD_IRQ_SRC[3:0]: begin
                            data_out <= {7'd0, coldboot};
                            if (state == 2'd0) coldboot <= 1'b0;
                        end
                        CMD_CONFIG[3:0]: begin
                            data_out <= rom_data;
                            rom_addr <= rom_addr + 1'b1;
                            config_read <= 1'b1;
                        end
                        default: ;                        // buttons and others: 0
                    endcase
                end
            end
        end
    end
endmodule
