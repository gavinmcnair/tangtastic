// The input target (SPI target 1) of the MiSTle companion protocol for the Mega
// Drive core. SPDX-License-Identifier: GPL-3.0-or-later. Written for this
// project.
//
//   command 0  status: replies version 1.0
//   command 1  key: bit 7 set = released, bits 6:0 = USB HID usage code
//              (modifier key n arrives as 0x68+n)
//   command 3  joystick: device, then byte 1 = {Y,X,B,A,up,down,left,right},
//              two bytes of analog position, byte 4 = {..,start,select,R,L}
//   command 4  local joystick port: none, replies 0
//
// Pads are given in the core's order {Z,Y,X,Mode,Start,C,B,A,Up,Down,Left,Right}.
// Gamepad buttons: X (west) = A, A (south) = B, B (east) = C, Y = Y, L = X,
// R = Z, Select = Mode, Start = Start.
//
// Keyboard (player 1): cursor keys; Z or left Ctrl = A, X or left Alt = B,
// C or Space = C; A S D = X Y Z; Enter = Start; right Shift or Tab = Mode.
//
// Players:
//   0  every gamepad plays player 1
//   1  the second gamepad (device 1) plays player 2, all others player 1
//   2  devices 0 to 3 play players 1 to 4 (3 and 4 in the J-Cart ports of the
//      Codemasters cartridges); any further one plays player 1
module hid_md (
    input  wire        clk,
    input  wire        reset,
    input  wire        release_all,  // the menu opened: no more reports come
    input  wire [1:0]  players,

    input  wire        data_in_strobe,
    input  wire        data_in_start,
    input  wire [7:0]  data_in,
    output reg  [7:0]  data_out,

    output reg  [11:0] pad1,
    output reg  [11:0] pad2,
    output reg  [11:0] pad3,
    output reg  [11:0] pad4
);
    reg [3:0] command;
    reg [2:0] state;
    reg [2:0] device;          // 0..3, or 4 = any further one

    // per source: {start, select, R, L} and the buttons byte
    reg [7:0] joy0, joy1, joy2, joy3, joyx;
    reg [3:0] ext0, ext1, ext2, ext3, extx;

    // held keys
    reg k_right, k_left, k_down, k_up, k_z, k_x, k_c, k_lctrl, k_lalt, k_space;
    reg k_a, k_s, k_d, k_enter, k_rshift, k_tab;

    wire pressed = !data_in[7];

    always @(posedge clk) begin
        if (reset) begin
            command <= 4'hf;
            state <= 3'd0;
            device <= 3'd0;
            data_out <= 8'h00;
        end else if (data_in_strobe) begin
            data_out <= 8'h00;
            if (data_in_start) begin
                command <= data_in[7:4] == 4'd0 ? data_in[3:0] : 4'hf;
                state <= 3'd0;
            end else begin
                if (state != 3'd7) state <= state + 3'd1;
                if (command == 4'd0 && state == 3'd0) data_out <= 8'h01;
                if (command == 4'd3 && state == 3'd0)
                    device <= data_in[7:2] != 6'd0 ? 3'd4 : {1'b0, data_in[1:0]};
            end
        end

        if (reset || release_all) begin
            joy0 <= 8'd0; joy1 <= 8'd0; joy2 <= 8'd0; joy3 <= 8'd0; joyx <= 8'd0;
            ext0 <= 4'd0; ext1 <= 4'd0; ext2 <= 4'd0; ext3 <= 4'd0; extx <= 4'd0;
            {k_right, k_left, k_down, k_up, k_z, k_x, k_c, k_lctrl} <= 8'd0;
            {k_lalt, k_space, k_a, k_s, k_d, k_enter, k_rshift, k_tab} <= 8'd0;
        end else if (data_in_strobe && !data_in_start) begin
            if (command == 4'd1 && state == 3'd0)
                case (data_in[6:0])
                    7'h4f: k_right  <= pressed;
                    7'h50: k_left   <= pressed;
                    7'h51: k_down   <= pressed;
                    7'h52: k_up     <= pressed;
                    7'h1d: k_z      <= pressed;
                    7'h1b: k_x      <= pressed;
                    7'h06: k_c      <= pressed;
                    7'h68: k_lctrl  <= pressed;
                    7'h6a: k_lalt   <= pressed;
                    7'h2c: k_space  <= pressed;
                    7'h04: k_a      <= pressed;
                    7'h16: k_s      <= pressed;
                    7'h07: k_d      <= pressed;
                    7'h28: k_enter  <= pressed;
                    7'h6d: k_rshift <= pressed;
                    7'h2b: k_tab    <= pressed;
                    default: ;
                endcase
            if (command == 4'd3) begin
                if (state == 3'd1) begin
                    if (device == 3'd0) joy0 <= data_in;
                    if (device == 3'd1) joy1 <= data_in;
                    if (device == 3'd2) joy2 <= data_in;
                    if (device == 3'd3) joy3 <= data_in;
                    if (device == 3'd4) joyx <= data_in;
                end
                if (state == 3'd4) begin
                    if (device == 3'd0) ext0 <= data_in[3:0];
                    if (device == 3'd1) ext1 <= data_in[3:0];
                    if (device == 3'd2) ext2 <= data_in[3:0];
                    if (device == 3'd3) ext3 <= data_in[3:0];
                    if (device == 3'd4) extx <= data_in[3:0];
                end
            end
        end
    end

    // a gamepad in the core's order
    function [11:0] md_pad(input [7:0] j, input [3:0] e);
        md_pad = {e[1], j[7], e[0], e[2], e[3], j[5], j[4], j[6],
                  j[3], j[2], j[1], j[0]};
    endfunction

    wire [11:0] keys = {k_d, k_s, k_a, k_rshift | k_tab, k_enter,
                        k_c | k_space, k_x | k_lalt, k_z | k_lctrl,
                        k_up, k_down, k_left, k_right};

    wire two  = players != 2'd0;
    wire four = players == 2'd2;
    wire [7:0] j1 = joy0 | joyx | (two ? 8'd0 : joy1) | (four ? 8'd0 : joy2 | joy3);
    wire [3:0] e1 = ext0 | extx | (two ? 4'd0 : ext1) | (four ? 4'd0 : ext2 | ext3);
    wire [11:0] p1 = md_pad(j1, e1) | keys;
    wire [11:0] p2 = two ? md_pad(joy1, ext1) : 12'd0;
    wire [11:0] p3 = four ? md_pad(joy2, ext2) : 12'd0;
    wire [11:0] p4 = four ? md_pad(joy3, ext3) : 12'd0;

    // opposite directions held together are dropped: a real pad cannot send
    // them and some games misbehave
    function [11:0] clean(input [11:0] p);
        clean = {p[11:4], p[3] & ~p[2], p[2] & ~p[3], p[1] & ~p[0], p[0] & ~p[1]};
    endfunction

    always @(posedge clk) begin
        pad1 <= clean(p1);
        pad2 <= clean(p2);
        pad3 <= clean(p3);
        pad4 <= clean(p4);
    end
endmodule
