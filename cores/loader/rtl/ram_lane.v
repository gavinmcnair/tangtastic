// One byte lane of CPU memory, in a form Gowin maps onto block RAM, with its
// start-up contents taken from a hex file.
module ram_lane #(
    parameter ADDR_BITS = 14,
    parameter INIT = "fw0.hex"
) (
    input  wire                 clk,
    input  wire                 ce,
    input  wire                 we,
    input  wire [ADDR_BITS-1:0] addr,
    input  wire [7:0]           din,
    output reg  [7:0]           dout
);
    reg [7:0] mem [0:(1 << ADDR_BITS) - 1];
    initial $readmemh(INIT, mem);

    always @(posedge clk)
        if (ce) begin
            if (we) mem[addr] <= din;
            else    dout <= mem[addr];
        end
endmodule
