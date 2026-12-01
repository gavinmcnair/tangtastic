// The Companion's input target (SPI target 1) for the Data East core. Written
// for this project, grown from arcade/rtl/hid_arcade.v.
// SPDX-License-Identifier: GPL-3.0-only
//
//   command 0  status: replies version 1.0
//   command 1  key: bit 7 set = released, bits 6:0 = USB HID usage code
//              (modifiers are sent as 0x68 + modifier bit number)
//   command 3  joystick: device, buttons, analogue x, analogue y, extra
//              buttons. buttons: 0 right, 1 left, 2 down, 3 up, 4..7 A B X Y.
//              extra: 0 L, 1 R, 2 Select, 3 Start
//
// Pad 0 is player 1, pad 1 is player 2, further pads also drive player 1.
//
//   control            pad            keyboard (player 1)
//   directions         d-pad, stick   cursor keys
//   button 1 (shoot)   A              Z, Space, left Ctrl
//   button 2 (jump)    B              X, left Alt
//   button 3 (twist)   X, Y           C, left Shift
//   coin               Select         5, Tab, right Shift (6: second coin slot)
//   start              Start          Enter, 1 (2: player 2's start)
//
// joy1 / joy2 are JTFRAME's, 1 = pressed here: 0 up, 1 down, 2 left, 3 right,
// 4..6 buttons 1..3. start / coin: bit 0 player or slot 1, bit 1 the second.
module hid_nd (
    input  wire       clk,
    input  wire       reset,
    input  wire       release_pads,   // the overlay opened: no more reports come
    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,
    output reg  [6:0] joy1,
    output reg  [6:0] joy2,
    output reg  [1:0] start,
    output reg  [1:0] coin
);
    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] device;
    reg [7:0] joy [0:3];       // buttons byte
    reg [3:0] extra [0:3];     // L, R, Select, Start

    reg k_right, k_left, k_up, k_down;
    reg k_z, k_space, k_lctrl, k_x, k_lalt, k_c, k_lshift;
    reg k_5, k_6, k_tab, k_rshift, k_1, k_2, k_enter;

    wire pressed = !data_in[7];
    integer i;

    always @(posedge clk) begin
        if (data_in_strobe) begin
            if (data_in_start) begin
                command <= data_in;
                state <= 4'd0;
                data_out <= 8'h00;
            end else begin
                if (state != 4'd15) state <= state + 4'd1;
                data_out <= 8'h00;
                case (command)
                    8'd0: if (state == 4'd0) data_out <= 8'h01;
                    8'd1: if (state == 4'd0)
                        case (data_in[6:0])
                            7'h4f: k_right  <= pressed;
                            7'h50: k_left   <= pressed;
                            7'h51: k_down   <= pressed;
                            7'h52: k_up     <= pressed;
                            7'h1d: k_z      <= pressed;
                            7'h2c: k_space  <= pressed;
                            7'h68: k_lctrl  <= pressed;
                            7'h1b: k_x      <= pressed;
                            7'h6a: k_lalt   <= pressed;
                            7'h06: k_c      <= pressed;
                            7'h69: k_lshift <= pressed;
                            7'h22: k_5      <= pressed;
                            7'h23: k_6      <= pressed;
                            7'h2b: k_tab    <= pressed;
                            7'h6d: k_rshift <= pressed;
                            7'h1e: k_1      <= pressed;
                            7'h1f: k_2      <= pressed;
                            7'h28: k_enter  <= pressed;
                            default: ;
                        endcase
                    8'd3: begin
                        if (state == 4'd0) device <= data_in;
                        if (state == 4'd1 && device < 8'd4) joy[device[1:0]] <= data_in;
                        if (state == 4'd4 && device < 8'd4) extra[device[1:0]] <= data_in[3:0];
                    end
                    default: ;
                endcase
            end
        end
        if (release_pads)
            // reports go to the menu while it is open, so a button held while
            // opening it would otherwise stay held
            for (i = 0; i < 4; i = i + 1) begin joy[i] <= 8'd0; extra[i] <= 4'd0; end
        if (reset) begin
            command <= 8'hff; state <= 4'd0; device <= 8'hff; data_out <= 8'h00;
            for (i = 0; i < 4; i = i + 1) begin joy[i] <= 8'd0; extra[i] <= 4'd0; end
            {k_right, k_left, k_up, k_down} <= 4'd0;
            {k_z, k_space, k_lctrl, k_x, k_lalt, k_c, k_lshift} <= 7'd0;
            {k_5, k_6, k_tab, k_rshift, k_1, k_2, k_enter} <= 7'd0;
        end
    end

    // pad report -> {button3, button2, button1, right, left, down, up}
    function [6:0] pad;
        input [7:0] j;
        pad = {j[6] | j[7], j[5], j[4], j[0], j[1], j[2], j[3]};
    endfunction

    wire [7:0] j1 = joy[0] | joy[2] | joy[3];
    wire [3:0] e1 = extra[0] | extra[2] | extra[3];

    always @(posedge clk) begin
        joy1 <= pad(j1) | {k_c | k_lshift, k_x | k_lalt, k_z | k_space | k_lctrl,
                           k_right, k_left, k_down, k_up};
        joy2 <= pad(joy[1]);
        start <= {extra[1][3] | k_2, e1[3] | k_1 | k_enter};
        coin  <= {extra[1][2] | k_6, e1[2] | k_5 | k_tab | k_rshift};
    end
endmodule
