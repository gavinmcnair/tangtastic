// The Companion's input target (SPI target 1) for the arcade core. Written for
// this project, grown from sms/rtl/hid_sms.v.
// SPDX-License-Identifier: GPL-3.0-only
//
//   command 0  status: replies version 1.0
//   command 1  key: bit 7 set = released, bits 6:0 = USB HID usage code
//              (modifiers are sent as 0x68 + modifier bit number)
//   command 3  joystick: device, buttons, analogue x, analogue y, extra
//              buttons. buttons: 0 right, 1 left, 2 down, 3 up, 4..7 A B X Y.
//              extra: 0 L, 1 R, 2 Select, 3 Start
//
// One player's controls come out; every pad (devices 0..3) and the keyboard
// drive them, as an upright cabinet has one set that both players share.
//
//   control      pad                 keyboard
//   directions   d-pad or stick      cursor keys
//   fire / hop   A, B, X, Y          Space, Z, X, left or right Ctrl, left Alt
//   coin         Select or L         5, 6, C, Tab, right Shift
//   start 1      Start               1, Enter
//   start 2      R                   2
//
// ctl: 0 right, 1 left, 2 up, 3 down, 4 fire, 5 coin, 6 start 1, 7 start 2
module hid_arcade (
    input  wire       clk,
    input  wire       reset,
    input  wire       release_pads,   // the overlay opened: no more reports come
    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,
    output wire [7:0] ctl
);
    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] device;
    reg [7:0] joy [0:3];       // buttons byte
    reg [3:0] extra [0:3];     // L, R, Select, Start

    // one flag per mapped key, so that releasing one of two keys with the same
    // meaning does not release the other
    reg k_right, k_left, k_up, k_down;
    reg k_space, k_z, k_x, k_lctrl, k_rctrl, k_lalt;
    reg k_5, k_6, k_c, k_tab, k_rshift;
    reg k_1, k_enter, k_2;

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
                            7'h2c: k_space  <= pressed;
                            7'h1d: k_z      <= pressed;
                            7'h1b: k_x      <= pressed;
                            7'h68: k_lctrl  <= pressed;
                            7'h6c: k_rctrl  <= pressed;
                            7'h6a: k_lalt   <= pressed;
                            7'h22: k_5      <= pressed;
                            7'h23: k_6      <= pressed;
                            7'h06: k_c      <= pressed;
                            7'h2b: k_tab    <= pressed;
                            7'h6d: k_rshift <= pressed;
                            7'h1e: k_1      <= pressed;
                            7'h28: k_enter  <= pressed;
                            7'h1f: k_2      <= pressed;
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
            // the Pico sends gamepad reports to its menu while that is open, so
            // a button held while opening it would otherwise stay held
            for (i = 0; i < 4; i = i + 1) begin joy[i] <= 8'd0; extra[i] <= 4'd0; end
        if (reset) begin
            command <= 8'hff; state <= 4'd0; device <= 8'hff; data_out <= 8'h00;
            for (i = 0; i < 4; i = i + 1) begin joy[i] <= 8'd0; extra[i] <= 4'd0; end
            {k_right, k_left, k_up, k_down} <= 4'd0;
            {k_space, k_z, k_x, k_lctrl, k_rctrl, k_lalt} <= 6'd0;
            {k_5, k_6, k_c, k_tab, k_rshift} <= 5'd0;
            {k_1, k_enter, k_2} <= 3'd0;
        end
    end

    wire [7:0] j = joy[0] | joy[1] | joy[2] | joy[3];
    wire [3:0] e = extra[0] | extra[1] | extra[2] | extra[3];

    assign ctl = {e[1] | k_2,
                  e[3] | k_1 | k_enter,
                  e[2] | e[0] | k_5 | k_6 | k_c | k_tab | k_rshift,
                  |j[7:4] | k_space | k_z | k_x | k_lctrl | k_rctrl | k_lalt,
                  j[2] | k_down,
                  j[3] | k_up,
                  j[1] | k_left,
                  j[0] | k_right};
endmodule
