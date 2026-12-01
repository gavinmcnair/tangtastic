// The companion's input target (SPI target 1) for the NES core. Written for
// this project, following the Pico firmware's hid.c.
//
//   command 0  status: replies version 1.0
//   command 1  key: bit 7 set = released, bits 6:0 = USB HID usage code
//              (modifier key n arrives as 0x68+n)
//   command 3  joystick: device, then byte 1 = {Y,X,B,A,up,down,left,right},
//              two bytes of analog position, byte 4 = {..,start,select,R,L}
//   command 4  local joystick port: none, replies 0
//
// Pads are given in the NES's own order: bit 0 A, 1 B, 2 Select, 3 Start,
// 4 Up, 5 Down, 6 Left, 7 Right. "turbo" is {B, A} held on the auto-fire
// buttons. Device 0 and the keyboard play player 1, device 1 player 2.
//
// Keyboard: cursor keys; X or left Ctrl = A; Z or left Alt = B; S / A =
// turbo A / turbo B; Enter = Start; Space or right Shift = Select.
//
// While the overlay is open the Pico keeps the reports to itself, so anything
// held is let go here when it opens: nothing stays stuck afterwards.
module hid_nes (
    input  wire       clk,
    input  wire       reset,
    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,

    input  wire       osd_open,
    input  wire       swap_ab,        // pad buttons A and B (and X and Y) exchanged

    output wire [7:0] pad1,
    output wire [7:0] pad2,
    output wire [1:0] turbo1,
    output wire [1:0] turbo2,
    output wire       menu_combo      // Select + Start alone on the first gamepad
);
    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] device;

    // per gamepad: buttons as received {Y,X,B,A,up,down,left,right} and
    // {start, select}
    reg [7:0] joy0, joy1;
    reg [1:0] extra0, extra1;

    // held keys
    reg k_right, k_left, k_down, k_up, k_x, k_z, k_lctrl, k_lalt, k_s, k_a;
    reg k_enter, k_kpenter, k_space, k_rshift;

    wire pressed = !data_in[7];

    always @(posedge clk) begin
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            device <= 8'hff;
            data_out <= 8'h00;
        end else if (data_in_strobe) begin
            if (data_in_start) begin
                command <= data_in;
                state <= 4'd0;
                data_out <= 8'h00;
            end else begin
                if (state != 4'd15) state <= state + 4'd1;
                data_out <= 8'h00;
                if (command == 8'd0 && state == 4'd0) data_out <= 8'h01;
                if (command == 8'd3 && state == 4'd0) device <= data_in;
            end
        end

        if (reset || osd_open) begin
            joy0 <= 8'd0; joy1 <= 8'd0;
            extra0 <= 2'd0; extra1 <= 2'd0;
            {k_right, k_left, k_down, k_up} <= 4'd0;
            {k_x, k_z, k_lctrl, k_lalt, k_s, k_a} <= 6'd0;
            {k_enter, k_kpenter, k_space, k_rshift} <= 4'd0;
        end else if (data_in_strobe && !data_in_start) begin
            if (command == 8'd1 && state == 4'd0)
                case (data_in[6:0])
                    7'h4f: k_right   <= pressed;
                    7'h50: k_left    <= pressed;
                    7'h51: k_down    <= pressed;
                    7'h52: k_up      <= pressed;
                    7'h1b: k_x       <= pressed;
                    7'h1d: k_z       <= pressed;
                    7'h68: k_lctrl   <= pressed;
                    7'h6a: k_lalt    <= pressed;
                    7'h16: k_s       <= pressed;
                    7'h04: k_a       <= pressed;
                    7'h28: k_enter   <= pressed;
                    7'h58: k_kpenter <= pressed;
                    7'h2c: k_space   <= pressed;
                    7'h6d: k_rshift  <= pressed;
                    default: ;
                endcase
            if (command == 8'd3) begin
                if (state == 4'd1 && device == 8'd0) joy0 <= data_in;
                if (state == 4'd1 && device == 8'd1) joy1 <= data_in;
                if (state == 4'd4 && device == 8'd0) extra0 <= data_in[3:2];
                if (state == 4'd4 && device == 8'd1) extra1 <= data_in[3:2];
            end
        end
    end

    // directions {right, left, down, up}; opposite ones held together are
    // dropped, which a real pad cannot send and some games mishandle
    function [3:0] clean(input [3:0] d);
        clean = {d[3] & ~d[2], d[2] & ~d[3], d[1] & ~d[0], d[0] & ~d[1]};
    endfunction

    // a gamepad byte in NES order
    function [7:0] nes_pad(input [7:0] j, input [1:0] extra, input swap,
                           input [7:0] keys);
        reg [3:0] d;
        reg a, b;
        begin
            d = clean({j[0] | keys[7], j[1] | keys[6], j[2] | keys[5], j[3] | keys[4]});
            a = (swap ? j[5] : j[4]) | keys[0];
            b = (swap ? j[4] : j[5]) | keys[1];
            nes_pad = {d[3], d[2], d[1], d[0],
                       extra[1] | keys[3], extra[0] | keys[2], b, a};
        end
    endfunction

    wire [7:0] keys = {k_right, k_left, k_down, k_up,
                       k_enter | k_kpenter, k_space | k_rshift,
                       k_z | k_lalt, k_x | k_lctrl};

    assign pad1 = nes_pad(joy0, extra0, swap_ab, keys);
    assign pad2 = nes_pad(joy1, extra1, swap_ab, 8'd0);
    assign turbo1 = {(swap_ab ? joy0[6] : joy0[7]) | k_a,
                     (swap_ab ? joy0[7] : joy0[6]) | k_s};
    assign turbo2 = {swap_ab ? joy1[6] : joy1[7],
                     swap_ab ? joy1[7] : joy1[6]};

    assign menu_combo = joy0 == 8'd0 && extra0 == 2'b11;
endmodule
