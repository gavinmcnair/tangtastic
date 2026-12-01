// The companion's input target (SPI target 1), reduced to what a menu needs:
// seven buttons, driven by any USB joystick or by the keyboard.
//
//   command 0  status: replies version 1.0
//   command 1  key: bit 7 set = released, bits 6:0 = USB HID usage code
//   command 3  joystick: device, then bits 0 right, 1 left, 2 down, 3 up,
//              4 button A, 5 button B, 6 button X; then two analogue bytes
//              (ignored) and
//              the further buttons: 0 left and 1 right shoulder, 2 Select, 3
//              Start, 4 left and 5 right trigger
// "capitals" is the left shoulder or Select, "numbers" the right one or Start
// (the on-screen keyboard's two switches).
// Keys: cursor keys, Enter (select), Escape/Backspace (back), F2 (the same as
// a pad's Select: the list filter, or capitals on the keyboard page), space or
// a pad's X (the list of keys), V (the visualisations; a pad's right trigger
// is the same, its left one goes round the other way).
//   command 4  local joystick port: none, replies 0
module hid_loader (
    input  wire       clk,
    input  wire       reset,
    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,
    // held: {keys, numbers, capitals, back, select, up, down, left, right}
    output wire [8:0] buttons,
    // for the menu's music and visualisations, held: {Delete or Backspace (for
    // what is being typed; Backspace is "back" too), the one before (left trigger), show (V, right trigger),
    // off/on (F5), pause (F6, Start), next (F4, right shoulder), previous (F3,
    // left shoulder)}
    output wire [6:0] music_keys
);
    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] device;
    reg [6:0] joy [0:7];
    reg [1:0] more [0:7];           // {numbers, capitals}
    // held keys: right, left, down, up, Enter, keypad Enter, space
    reg key_right, key_left, key_down, key_up, key_enter, key_kpenter, key_space;
    reg key_escape, key_backspace;
    reg key_filter;                 // F2: the same bit as a pad's Select
    reg key_f3, key_f4, key_f5, key_f6, key_v, key_del;
    // {right trigger, left trigger, Start, right shoulder, left shoulder}
    reg [4:0] pad [0:7];

    wire pressed = !data_in[7];

    integer i;
    always @(posedge clk) begin
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            device <= 8'hff;
            data_out <= 8'h00;
            for (i = 0; i < 8; i = i + 1) joy[i] <= 7'd0;
            for (i = 0; i < 8; i = i + 1) more[i] <= 2'd0;
            for (i = 0; i < 8; i = i + 1) pad[i] <= 5'd0;
            {key_f3, key_f4, key_f5, key_f6, key_v, key_del} <= 6'd0;
            {key_right, key_left, key_down, key_up} <= 4'd0;
            {key_enter, key_kpenter, key_space} <= 3'd0;
            {key_escape, key_backspace} <= 2'd0;
            key_filter <= 1'b0;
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
                            7'h4f: key_right   <= pressed;
                            7'h50: key_left    <= pressed;
                            7'h51: key_down    <= pressed;
                            7'h52: key_up      <= pressed;
                            7'h28: key_enter   <= pressed;
                            7'h58: key_kpenter <= pressed;
                            7'h2c: key_space   <= pressed;
                            7'h29: key_escape  <= pressed;
                            7'h2a: key_backspace <= pressed;
                            7'h3b: key_filter <= pressed;
                            7'h3c: key_f3 <= pressed;
                            7'h3d: key_f4 <= pressed;
                            7'h3e: key_f5 <= pressed;
                            7'h3f: key_f6 <= pressed;
                            7'h19: key_v  <= pressed;
                            7'h4c: key_del <= pressed;
                            default: ;
                        endcase
                    8'd3: begin
                        if (state == 4'd0) device <= data_in;
                        if (state == 4'd1 && device < 8'd8) joy[device[2:0]] <= data_in[6:0];
                        if (state == 4'd4 && device < 8'd8) begin
                            more[device[2:0]] <= {data_in[1] | data_in[3], data_in[0] | data_in[2]};
                            pad[device[2:0]] <= {data_in[5:3], data_in[1:0]};
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

    wire [6:0] any_joy = joy[0] | joy[1] | joy[2] | joy[3] |
                         joy[4] | joy[5] | joy[6] | joy[7];
    wire [1:0] any_more = more[0] | more[1] | more[2] | more[3] |
                          more[4] | more[5] | more[6] | more[7];
    assign buttons = {any_joy[6] | key_space, any_more[1], any_more[0] | key_filter,
        any_joy[5:0] | {key_escape | key_backspace, key_enter | key_kpenter,
                        key_up, key_down, key_left, key_right}};
    wire [4:0] any_pad = pad[0] | pad[1] | pad[2] | pad[3] |
                         pad[4] | pad[5] | pad[6] | pad[7];
    assign music_keys = {key_del | key_backspace, any_pad[3], key_v | any_pad[4], key_f5,
        key_f6 | any_pad[2], key_f4 | any_pad[1], key_f3 | any_pad[0]};
endmodule
