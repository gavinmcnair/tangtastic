// The Companion's input target (SPI target 1) for the Vectrex core. Written for
// this project, grown from arcade/rtl/hid_arcade.v.
// SPDX-License-Identifier: GPL-3.0-only
//
//   command 1  key: bit 7 set = released, bits 6:0 = USB HID usage code
//   command 3  joystick: device, buttons, analogue x, analogue y, extra
//              buttons: 0 right, 1 left, 2 down, 3 up, 4..7 A B X Y
//              extra: 0 L, 1 R, 2 Select, 3 Start;  0x80 is the stick's centre
//
// One player: every pad (devices 0..3) and the keyboard drive the same controls.
//   console        pad                          keyboard
//   stick          analog stick, else d-pad     cursor keys (full deflection)
//   buttons 1..4   A B X Y                      Z X C V (Space also is button 1)
//   button 4 also  Start                        Enter (the usual "fire / go")
//
// ctl: 0 right, 1 left, 2 up, 3 down, 4..7 buttons 1..4
// ctl_pad: 0 select, 1 start
module hid_vectrex (
    input  wire       clk,
    input  wire       reset,
    input  wire       release_pads,
    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,
    output wire [7:0] ctl,
    output wire [3:0] ctl_pad,
    output wire signed [7:0] pot_x,
    output wire signed [7:0] pot_y
);
    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] device;
    reg [7:0] joy [0:3];
    reg [7:0] ax [0:3];
    reg [7:0] ay [0:3];
    reg [3:0] extra [0:3];

    reg k_right, k_left, k_up, k_down;
    reg k_z, k_x, k_c, k_v, k_space, k_enter;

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
                            7'h4f: k_right <= pressed;
                            7'h50: k_left  <= pressed;
                            7'h51: k_down  <= pressed;
                            7'h52: k_up    <= pressed;
                            7'h1d: k_z     <= pressed;
                            7'h1b: k_x     <= pressed;
                            7'h06: k_c     <= pressed;
                            7'h19: k_v     <= pressed;
                            7'h2c: k_space <= pressed;
                            7'h28: k_enter <= pressed;
                            default: ;
                        endcase
                    8'd3: begin
                        if (state == 4'd0) device <= data_in;
                        if (state == 4'd1 && device < 8'd4) joy[device[1:0]] <= data_in;
                        if (state == 4'd2 && device < 8'd4) ax[device[1:0]] <= data_in;
                        if (state == 4'd3 && device < 8'd4) ay[device[1:0]] <= data_in;
                        if (state == 4'd4 && device < 8'd4) extra[device[1:0]] <= data_in[3:0];
                    end
                    default: ;
                endcase
            end
        end
        if (release_pads)
            for (i = 0; i < 4; i = i + 1) begin
                joy[i] <= 8'd0; extra[i] <= 4'd0; ax[i] <= 8'd0; ay[i] <= 8'd0;
            end
        if (reset) begin
            command <= 8'hff; state <= 4'd0; device <= 8'hff; data_out <= 8'h00;
            for (i = 0; i < 4; i = i + 1) begin
                joy[i] <= 8'd0; extra[i] <= 4'd0; ax[i] <= 8'd0; ay[i] <= 8'd0;
            end
            {k_right, k_left, k_up, k_down} <= 4'd0;
            {k_z, k_x, k_c, k_v, k_space, k_enter} <= 6'd0;
        end
    end

    wire [7:0] j = joy[0] | joy[1] | joy[2] | joy[3];
    wire [3:0] e = extra[0] | extra[1] | extra[2] | extra[3];
    wire right = j[0] | k_right, left = j[1] | k_left, down = j[2] | k_down, up = j[3] | k_up;
    assign ctl = {j[7] | k_v | k_enter | e[3], j[6] | k_c, j[5] | k_x, j[4] | k_z | k_space,
                  down, up, left, right};
    assign ctl_pad = {2'b00, e[3], e[2]};

    // the first pad with an analogue reading (0 means none) wins
    reg [7:0] sx, sy;
    always @* begin
        sx = 8'd0; sy = 8'd0;
        for (i = 3; i >= 0; i = i - 1)
            if (ax[i] != 8'd0 || ay[i] != 8'd0) begin sx = ax[i]; sy = ay[i]; end
    end
    wire analog = sx != 8'd0 || sy != 8'd0;
    wire signed [7:0] sxs = sx ^ 8'h80;
    wire signed [7:0] sys_ = sy ^ 8'h80;
    wire dead_x = sxs > -8'sd8 && sxs < 8'sd8;
    wire dead_y = sys_ > -8'sd8 && sys_ < 8'sd8;
    assign pot_x = (analog && !dead_x) ? sxs :
                   right ? 8'sd127 : left ? -8'sd127 : 8'sd0;
    // the pad's Y grows downward; the console's grows upward
    assign pot_y = (analog && !dead_y) ? (sys_ == -8'sd128 ? 8'sd127 : -sys_) :
                   up ? 8'sd127 : down ? -8'sd127 : 8'sd0;
endmodule
