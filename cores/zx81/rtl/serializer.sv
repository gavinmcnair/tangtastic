// SPDX-License-Identifier: GPL-3.0-only
// The 10:1 output stage for vendor/hdmi/hdmi.sv on the GW2AR, in place of the
// library's serializer.sv (which only knows Xilinx and Altera parts). The
// fourth channel is the pixel clock itself, as in loader/rtl/top.v.
module serializer
#(
    parameter int NUM_CHANNELS = 3,
    parameter real VIDEO_RATE = 74.25E6
)
(
    input logic clk_pixel,
    input logic clk_pixel_x5,
    input logic reset,
    input logic [9:0] tmds_internal [NUM_CHANNELS-1:0],
    output logic [2:0] tmds,
    output logic tmds_clock
);
    logic [9:0] sym [3:0];
    assign sym[0] = tmds_internal[0];
    assign sym[1] = tmds_internal[1];
    assign sym[2] = tmds_internal[2];
    assign sym[3] = 10'b0000011111;

    logic [3:0] serial;
    genvar i;
    generate
        for (i = 0; i < 4; i = i + 1) begin : ser
            OSER10 oser (
                .Q(serial[i]),
                .D0(sym[i][0]), .D1(sym[i][1]), .D2(sym[i][2]), .D3(sym[i][3]),
                .D4(sym[i][4]), .D5(sym[i][5]), .D6(sym[i][6]), .D7(sym[i][7]),
                .D8(sym[i][8]), .D9(sym[i][9]),
                .PCLK(clk_pixel), .FCLK(clk_pixel_x5), .RESET(reset)
            );
        end
    endgenerate

    assign tmds = serial[2:0];
    assign tmds_clock = serial[3];
endmodule
