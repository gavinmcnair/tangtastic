// System control (SPI target 0) of the 286 machine: identification, the settings of
// the core's menu, the buttons, interrupts, and the menu description (config.xml).
// The command set is MiSTle's (MiSTeryNano sysctrl.v, firmware sysctrl.c).
//
// Settings:  R  1 = the PC is held in reset      B  0 = start from A: first, 1 = C: first
//            V  volume 0-3 (mute, low, normal, high)
//            J  the pads: 0 = not used, 1 = joysticks at port 201h, 2 = mouse
//
// reset is the power-on reset only.
//
// Copyright (C) 2026. GPL-3.0-or-later. Written from the command set as used in
// loader/rtl/sysctrl_loader.v of this project.
`timescale 1ns/1ps
module sysctrl_pc #(
    parameter CONFIG_HEX = "config.hex",
    parameter int RESET_TIMEOUT = 0          // if not 0: run after this many clocks without a companion
) (
    input  logic       clk,
    input  logic       reset,
    input  logic       data_in_strobe,
    input  logic       data_in_start,
    input  logic [7:0] data_in,
    output logic [7:0] data_out,
    output logic       int_out_n,            // to the companion, low = something pending
    input  logic [7:0] int_in,               // bit 3: SD card
    output logic [7:0] int_ack,
    input  logic [1:0] buttons,              // bit 1: opens the menu; bit 0: the reset button
    output logic       system_reset,
    output logic       boot_c_first,
    output logic [1:0] volume,
    output logic       joystick_on,
    output logic       pad_mouse
);
    logic [7:0] config_rom [0:2047];
    initial $readmemh(CONFIG_HEX, config_rom);
    logic [10:0] rom_addr;
    logic [7:0]  rom_q;
    always_ff @(posedge clk) rom_q <= config_rom[rom_addr];

    logic [7:0] command, id;
    logic [3:0] state;
    logic       coldboot, sys_int;
    logic [1:0] buttons_s, buttons_q;
    logic       buttons_armed;               // a change will be reported

    assign int_out_n = !(int_in != 8'h00 || sys_int);

    always_ff @(posedge clk) begin
        buttons_s <= buttons;
        buttons_q <= buttons_s;
        int_ack <= 8'h00;
        if (int_ack[0]) sys_int <= 1'b0;
        if (buttons_armed && buttons_q != buttons_s) begin sys_int <= 1'b1; buttons_armed <= 1'b0; end

        if (data_in_strobe) begin
            if (data_in_start) begin
                command <= data_in;
                state <= '0;
                rom_addr <= '0;
                data_out <= 8'h00;
            end else begin
                if (state != 4'd15) state <= state + 4'd1;
                data_out <= 8'h00;
                case (command)
                    8'd0: begin                              // status: magic, then core id 0
                        if (state == 4'd0) data_out <= 8'h5C;
                        if (state == 4'd1) data_out <= 8'h42;
                    end
                    8'd3: begin                              // buttons
                        data_out <= {6'b0, buttons_q};
                        buttons_armed <= 1'b1;
                    end
                    8'd4: begin                              // set a value
                        if (state == 4'd0) id <= data_in;
                        if (state == 4'd1) begin
                            if (id == "R") system_reset <= data_in[0] | data_in[1];
                            if (id == "B") boot_c_first <= data_in[0];
                            if (id == "V") volume <= data_in[1:0];
                            if (id == "J") begin joystick_on <= data_in[1:0] == 2'd1; pad_mouse <= data_in[1:0] == 2'd2; end
                        end
                    end
                    8'd5: begin                              // interrupt control
                        if (state == 4'd0) int_ack <= data_in;
                        data_out <= {int_in[7:1], sys_int};
                    end
                    8'd6: begin                              // interrupt source
                        data_out <= {5'b0, !buttons_armed, 1'b0, coldboot};
                        if (state == 4'd0) coldboot <= 1'b0;
                    end
                    8'd8: begin                              // the menu description
                        data_out <= rom_q;
                        rom_addr <= rom_addr + 11'd1;
                    end
                    default: ;
                endcase
            end
        end

        if (reset) begin
            command <= 8'hFF; state <= '0; id <= '0; data_out <= 8'h00; int_ack <= 8'h00;
            coldboot <= 1'b1; sys_int <= 1'b1; buttons_armed <= 1'b1; rom_addr <= '0;
            system_reset <= 1'b1; boot_c_first <= 1'b0; volume <= 2'd2; joystick_on <= 1'b0; pad_mouse <= 1'b1;
        end
    end
endmodule
