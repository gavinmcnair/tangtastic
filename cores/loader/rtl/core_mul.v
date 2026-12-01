// A multiplier for the menu program, which has none of its own (fw/balls.c):
// 18 bits by 18, signed.  The product stands from two clocks after the factors.
// Checked as Gowin builds it by sim/netlist_visuals.sh.
module core_mul (
    input  wire               clk,
    input  wire               put_a,
    input  wire               put_b,
    input  wire signed [17:0] value,
    output reg  signed [31:0] product
);
    reg signed [17:0] a = 18'sd0, b = 18'sd0;
    wire signed [35:0] full = a * b;
    always @(posedge clk) begin
        if (put_a) a <= value;
        if (put_b) b <= value;
        product <= full[31:0];
    end
endmodule
