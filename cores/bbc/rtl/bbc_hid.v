// The Companion's input target (SPI target 1). Written for this project from
// the protocol description (FPGA-Companion SPI.md) and the Pico's hid.c.
//
//   command 0  status: replies version 1.0
//   command 1  key: byte 0 bit 7 set = released, bits 6:0 = USB HID usage
//              (modifier n arrives as 0x68+n). Further bytes (the usage
//              again and PS/2 codes) are ignored.
//   command 2  mouse: ignored
//   command 3  joystick: device, then bits 0 right, 1 left, 2 down, 3 up,
//              4 A, 5 B, 6 X, 7 Y; then analogue X, analogue Y, more buttons
//   command 4  local joystick port: none, replies 0
// Joystick devices 0 and 1 are the two players; others are ignored.
`default_nettype none
module bbc_hid (
    input  wire       clk,
    input  wire       reset,
    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,

    // overlay open: the Pico stops forwarding releases, so let go of everything
    input  wire       release_all,

    output reg        key_strobe,     // one clock
    output reg  [6:0] key_code,
    output reg        key_pressed,

    output reg  [7:0] joy0, joy1,     // buttons and directions, active high
    output reg  [7:0] joy0_x, joy0_y, // 0 left/up, 128 centre, 255 right/down
    output reg  [7:0] joy1_x, joy1_y
);
    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] device;

    always @(posedge clk) begin
        key_strobe <= 1'b0;
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            device <= 8'hff;
            data_out <= 8'h00;
            key_code <= 7'd0;
            key_pressed <= 1'b0;
            joy0 <= 8'd0;     joy1 <= 8'd0;
            joy0_x <= 8'h80;  joy0_y <= 8'h80;
            joy1_x <= 8'h80;  joy1_y <= 8'h80;
        end else begin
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
                        8'd1: if (state == 4'd0) begin
                            key_strobe <= 1'b1;
                            key_code <= data_in[6:0];
                            key_pressed <= !data_in[7];
                        end
                        8'd3: begin
                            if (state == 4'd0) device <= data_in;
                            if (device == 8'd0) begin
                                if (state == 4'd1) joy0 <= data_in;
                                if (state == 4'd2) joy0_x <= data_in;
                                if (state == 4'd3) joy0_y <= data_in;
                            end
                            if (device == 8'd1) begin
                                if (state == 4'd1) joy1 <= data_in;
                                if (state == 4'd2) joy1_x <= data_in;
                                if (state == 4'd3) joy1_y <= data_in;
                            end
                        end
                        default: ;
                    endcase
                end
            end
            if (release_all) begin
                joy0 <= 8'd0;     joy1 <= 8'd0;
                joy0_x <= 8'h80;  joy0_y <= 8'h80;
                joy1_x <= 8'h80;  joy1_y <= 8'h80;
            end
        end
    end
endmodule
`default_nettype wire
