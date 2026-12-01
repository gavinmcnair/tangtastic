// Companion joysticks to the BBC's analogue port, or to the keyboard.
//
// mode 0 digital: the upstream core's switched joysticks (directions give full
//                 deflection on the ADC channels)
// mode 1 analogue: the stick's position goes to the ADC; a direction pad still
//                 gives full deflection
// mode 2 keys:    player 1 presses Z X : / RETURN SPACE, the port stays idle
// Any of the four face buttons is fire. In keys mode A (and X) is RETURN and
// B (and Y) is SPACE.
`default_nettype none
module bbc_joystick (
    input  wire        clk,
    input  wire [1:0]  mode,
    input  wire        swap,

    input  wire [7:0]  joy0, joy1,    // 0 right 1 left 2 down 3 up 4.. buttons
    input  wire [7:0]  joy0_x, joy0_y,
    input  wire [7:0]  joy1_x, joy1_y,

    // to the core, active low: 0 up, 1 down, 2 left, 3 right, 4 fire
    output reg  [4:0]  joystick1, joystick2,
    output reg         analog_js1, analog_js2,
    output reg  [11:0] adc_ch0, adc_ch1, adc_ch2, adc_ch3,
    output reg         fire1_n, fire2_n,

    output reg  [5:0]  joy_keys       // {B, A, up, down, left, right}
);
    wire keys = mode == 2'd2;
    wire analogue = mode == 2'd1;

    wire [7:0] a  = swap ? joy1 : joy0;
    wire [7:0] ax = swap ? joy1_x : joy0_x;
    wire [7:0] ay = swap ? joy1_y : joy0_y;
    wire [7:0] b  = swap ? joy0 : joy1;
    wire [7:0] bx = swap ? joy0_x : joy1_x;
    wire [7:0] by = swap ? joy0_y : joy1_y;

    function [4:0] switched(input [7:0] j);
        switched = ~{|j[7:4], j[0], j[1], j[2], j[3]};
    endfunction

    // The BBC's converter reads high for left and for up.
    function [11:0] axis(input low_dir, input high_dir, input [7:0] position);
        axis = low_dir  ? 12'hfff :
               high_dir ? 12'h000 : {~position, ~position[7:4]};
    endfunction

    always @(posedge clk) begin
        joystick1 <= keys ? 5'b11111 : switched(a);
        joystick2 <= switched(b);
        analog_js1 <= analogue;
        analog_js2 <= analogue;
        adc_ch0 <= axis(a[1], a[0], ax);
        adc_ch1 <= axis(a[3], a[2], ay);
        adc_ch2 <= axis(b[1], b[0], bx);
        adc_ch3 <= axis(b[3], b[2], by);
        fire1_n <= !(|a[7:4]);
        fire2_n <= !(|b[7:4]);
        joy_keys <= keys ? {a[5] | a[7], a[4] | a[6], a[3], a[2], a[1], a[0]}
                         : 6'd0;
    end
endmodule
`default_nettype wire
