// SPDX-License-Identifier: GPL-3.0-only
// The Companion's input target (SPI target 1): keys and joysticks.
//
//   command 0  status: replies version 1.0
//   command 1  key: bit 7 set = released, bits 6:0 = USB HID usage code
//              (modifiers arrive as 68h..6Fh); further bytes are ignored
//   command 3  joystick: device, then bits 0 right, 1 left, 2 down, 3 up,
//              4 A, 5 B, 6 X, 7 Y; analog X, analog Y; then bits 0 L, 1 R,
//              2 Select, 3 Start
//
// All pads are merged into one joystick, any of A, B, X, Y firing, as the
// MiSTer core merges its two. Select+Start on a pad is reported as the board's
// second button, which makes the Pico open or close its menu.
module hid_zx81 (
    input  wire       clk,
    input  wire       reset,
    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,

    output reg        key_strobe,
    output reg  [7:0] key_code,
    output reg        key_down,

    output wire [4:0] joy,            // {fire, up, down, left, right}
    output wire       menu_button
);
    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] device;
    reg [7:0] pad [0:7];
    reg [1:0] meta [0:7];             // {Start, Select}

    integer i;
    always @(posedge clk) begin
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            device <= 8'hff;
            data_out <= 8'h00;
            key_strobe <= 1'b0;
            key_code <= 8'h00;
            key_down <= 1'b0;
            for (i = 0; i < 8; i = i + 1) begin
                pad[i] <= 8'd0;
                meta[i] <= 2'd0;
            end
        end else begin
            key_strobe <= 1'b0;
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
                            key_code <= {1'b0, data_in[6:0]};
                            key_down <= !data_in[7];
                        end
                        8'd3: begin
                            if (state == 4'd0) device <= data_in;
                            if (device < 8'd8) begin
                                if (state == 4'd1) pad[device[2:0]] <= data_in;
                                if (state == 4'd4) meta[device[2:0]] <= data_in[3:2];
                            end
                        end
                        default: ;
                    endcase
                end
            end
        end
    end

    wire [7:0] all = pad[0] | pad[1] | pad[2] | pad[3] |
                     pad[4] | pad[5] | pad[6] | pad[7];
    assign joy = {|all[7:4], all[3], all[2], all[1], all[0]};

    assign menu_button = (&meta[0]) | (&meta[1]) | (&meta[2]) | (&meta[3]) |
                         (&meta[4]) | (&meta[5]) | (&meta[6]) | (&meta[7]);
endmodule
