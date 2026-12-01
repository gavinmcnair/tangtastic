// What the visualisations share.  Only one of them shows at a time, so one wave
// table serves whatever is worked out between lines and pictures, and one pair of
// block memories the oscilloscope's samples (left and right) and the ball
// plane's lines (even and odd).

// The place of a pixel, LEAD clocks ahead of the picture's (behind it, if
// negative): each effect is given one as far ahead as it takes, so that their
// colours all come out together.  px runs 0..1649 with py the line px is in.
module vis_pos #(
    parameter signed [4:0] LEAD = 5'sd0
) (
    input  wire        clk,
    input  wire [10:0] x,
    input  wire [9:0]  y,
    input  wire [9:0]  coming,      // the line after y
    output reg  [10:0] px,
    output reg  [9:0]  py
);
    localparam signed [11:0] WRAP = LEAD >= 0 ? 12'sd1649 - LEAD : -LEAD - 12'sd1;
    initial begin
        px = 11'd0; py = 10'd0;
    end
    always @(posedge clk)
        if (x == WRAP[10:0]) begin
            px <= 11'd0;
            py <= LEAD > 0 ? coming : y;
        end else
            px <= px + 11'd1;
endmodule

// two of 1024 x 8, each its own addresses, one clock to read
module vis_ram (
    input  wire        clk,
    input  wire [1:0]  we,
    input  wire [19:0] waddr,       // the second's in the upper halves
    input  wire [15:0] wdata,
    input  wire [19:0] raddr,
    output wire [15:0] rdata
);
    genvar b;
    generate for (b = 0; b < 2; b = b + 1) begin : bank
        reg [7:0] store [0:1023];
        reg [7:0] out;
        integer i;
        initial for (i = 0; i < 1024; i = i + 1) store[i] = 8'd0;
        always @(posedge clk)
            if (we[b])
                store[waddr[10 * b +: 10]] <= wdata[8 * b +: 8];
        always @(posedge clk)
            out <= store[raddr[10 * b +: 10]];
        assign rdata[8 * b +: 8] = out;
    end endgenerate
endmodule
