// The companion's input target (SPI target 1) for the Master System / Game
// Gear core. Written for this project.
//
//   command 0  status: replies version 1.0
//   command 1  key: bit 7 set = released, bits 6:0 = USB HID usage code
//              (modifiers are sent as 0x68 + modifier bit number); further
//              bytes are the same key again and are ignored
//   command 3  joystick: device, buttons, analogue x, analogue y, extra
//              buttons. buttons: 0 right, 1 left, 2 down, 3 up, 4 A, 5 B,
//              6 X, 7 Y. extra: bit 3 start
//   command 4  local joystick port: none, replies 0
//
// pad bits: 0 right, 1 left, 2 down, 3 up, 4 button 1, 5 button 2,
//           6 pause (Master System) / start (Game Gear)
//
// Keyboard, player 1: cursor keys; Z or left Ctrl or Space = 1;
// X or left Alt = 2; Enter or P = pause/start.
// Player 2: W A S D; G = 1; H = 2.
module hid_sms (
    input  wire       clk,
    input  wire       reset,
    input  wire       release_pads,   // the overlay opened: no more reports come
    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,
    output wire [6:0] pad1,
    output wire [6:0] pad2
);
    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] device;
    reg [7:0] joy0, joy1;      // buttons byte
    reg       start0, start1;  // start button of the extra byte

    // one flag per mapped key, so that releasing one of two keys with the
    // same meaning does not release the other
    reg k_right, k_left, k_down, k_up, k_z, k_ctrl, k_space, k_x, k_alt,
        k_enter, k_p;
    reg k2_up, k2_left, k2_down, k2_right, k2_1, k2_2;

    wire pressed = !data_in[7];

    always @(posedge clk) begin
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            device <= 8'hff;
            data_out <= 8'h00;
            joy0 <= 8'd0; joy1 <= 8'd0;
            start0 <= 1'b0; start1 <= 1'b0;
            {k_right, k_left, k_down, k_up, k_z, k_ctrl, k_space, k_x} <= 8'd0;
            {k_alt, k_enter, k_p} <= 3'd0;
            {k2_up, k2_left, k2_down, k2_right, k2_1, k2_2} <= 6'd0;
        end else if (release_pads) begin
            // the Pico sends gamepad reports to its menu while that is open, so
            // a button held while opening it would otherwise stay held
            joy0 <= 8'd0; joy1 <= 8'd0;
            start0 <= 1'b0; start1 <= 1'b0;
        end else if (data_in_strobe) begin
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
                            7'h68: k_ctrl   <= pressed;
                            7'h2c: k_space  <= pressed;
                            7'h1b: k_x      <= pressed;
                            7'h6a: k_alt    <= pressed;
                            7'h28: k_enter  <= pressed;
                            7'h13: k_p      <= pressed;
                            7'h1a: k2_up    <= pressed;
                            7'h04: k2_left  <= pressed;
                            7'h16: k2_down  <= pressed;
                            7'h07: k2_right <= pressed;
                            7'h0a: k2_1     <= pressed;
                            7'h0b: k2_2     <= pressed;
                            default: ;
                        endcase
                    8'd3: begin
                        if (state == 4'd0) device <= data_in;
                        if (state == 4'd1) begin
                            if (device == 8'd0) joy0 <= data_in;
                            if (device == 8'd1) joy1 <= data_in;
                        end
                        if (state == 4'd4) begin
                            if (device == 8'd0) start0 <= data_in[3];
                            if (device == 8'd1) start1 <= data_in[3];
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

    assign pad1 = {start0 | k_enter | k_p,
                   joy0[5] | joy0[7] | k_x | k_alt,
                   joy0[4] | joy0[6] | k_z | k_ctrl | k_space,
                   joy0[3] | k_up, joy0[2] | k_down,
                   joy0[1] | k_left, joy0[0] | k_right};
    assign pad2 = {start1,
                   joy1[5] | joy1[7] | k2_2,
                   joy1[4] | joy1[6] | k2_1,
                   joy1[3] | k2_up, joy1[2] | k2_down,
                   joy1[1] | k2_left, joy1[0] | k2_right};
endmodule
