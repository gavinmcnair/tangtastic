// The Companion's input target (SPI target 1) for the Uzebox core. Written for
// this project, grown from vectrex/rtl/hid_vectrex.v.
// SPDX-License-Identifier: GPL-3.0-only
//
//   command 1  key: bit 7 set = released, bits 6:0 = USB HID usage code
//              (modifier n arrives as 0x68 + n)
//   command 3  joystick: device, buttons, analogue x, analogue y, extra
//              buttons: 0 right, 1 left, 2 down, 3 up, 4..7 A B X Y
//              extra: 0 L, 1 R, 2 Select, 3 Start
//
// Output: the Super Nintendo bit order the Uzebox kernel reads, 1 = pressed:
//   0 B, 1 Y, 2 Select, 3 Start, 4 Up, 5 Down, 6 Left, 7 Right,
//   8 A, 9 X, 10 L, 11 R
//
// Pad 0 is player 1, pad 1 is player 2, further pads also drive player 1.
// Keyboard (player 1): cursor keys, Z = B, X = A, A = Y, S = X, Q = L, W = R,
// Enter = Start, right Shift or Tab = Select, Space = A.
module hid_uze (
    input  wire        clk,
    input  wire        reset,
    input  wire        release_pads,
    input  wire        by_position,   // 0: A is A; 1: lower button is B
    input  wire        data_in_strobe,
    input  wire        data_in_start,
    input  wire [7:0]  data_in,
    output reg  [7:0]  data_out,
    output reg  [11:0] pad1,
    output reg  [11:0] pad2,
    output reg         pad2_seen      // a second pad has reported
);
    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] device;
    reg [7:0] joy [0:3];
    reg [3:0] extra [0:3];

    reg k_right, k_left, k_up, k_down;
    reg k_z, k_x, k_a, k_s, k_q, k_w, k_enter, k_rshift, k_tab, k_space;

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
                            7'h1b: k_x      <= pressed;
                            7'h04: k_a      <= pressed;
                            7'h16: k_s      <= pressed;
                            7'h14: k_q      <= pressed;
                            7'h1a: k_w      <= pressed;
                            7'h28: k_enter  <= pressed;
                            7'h6d: k_rshift <= pressed;
                            7'h2b: k_tab    <= pressed;
                            7'h2c: k_space  <= pressed;
                            default: ;
                        endcase
                    8'd3: begin
                        if (state == 4'd0) device <= data_in;
                        if (state == 4'd1 && device < 8'd4) joy[device[1:0]] <= data_in;
                        if (state == 4'd1 && device == 8'd1) pad2_seen <= 1'b1;
                        if (state == 4'd4 && device < 8'd4) extra[device[1:0]] <= data_in[3:0];
                    end
                    default: ;
                endcase
            end
        end
        if (release_pads)
            for (i = 0; i < 4; i = i + 1) begin
                joy[i] <= 8'd0; extra[i] <= 4'd0;
            end
        if (reset) begin
            command <= 8'hff; state <= 4'd0; device <= 8'hff; data_out <= 8'h00;
            pad2_seen <= 1'b0;
            for (i = 0; i < 4; i = i + 1) begin
                joy[i] <= 8'd0; extra[i] <= 4'd0;
            end
            {k_right, k_left, k_up, k_down} <= 4'd0;
            {k_z, k_x, k_a, k_s, k_q, k_w} <= 6'd0;
            {k_enter, k_rshift, k_tab, k_space} <= 4'd0;
        end
    end

    // pad report -> console order
    function [11:0] snes;
        input [7:0] j;
        input [3:0] e;
        input       pos;
        snes = {e[1], e[0],
                pos ? j[7] : j[6],          // X
                pos ? j[5] : j[4],          // A
                j[0], j[1], j[2], j[3],     // right left down up
                e[3], e[2],                 // start select
                pos ? j[6] : j[7],          // Y
                pos ? j[4] : j[5]};         // B
    endfunction

    wire [7:0] j1 = joy[0] | joy[2] | joy[3];
    wire [3:0] e1 = extra[0] | extra[2] | extra[3];
    wire [11:0] keys = {k_w, k_q, k_s, k_x | k_space,
                        k_right, k_left, k_down, k_up,
                        k_enter, k_rshift | k_tab, k_a, k_z};

    always @(posedge clk) begin
        pad1 <= snes(j1, e1, by_position) | keys;
        pad2 <= snes(joy[1], extra[1], by_position);
    end
endmodule
