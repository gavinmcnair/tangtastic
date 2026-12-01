// A ROM that is written from the game file while the machine is held, and read
// synchronously (one clock) as the original's PROMs and ROMs were in the
// upstream project. Block RAM on the Gowin parts.
// SPDX-License-Identifier: GPL-3.0-only
module pm_rom #(
    parameter AW = 12,
    parameter DW = 8
) (
    input  wire          clk,
    input  wire          we,
    input  wire [AW-1:0] wa,
    input  wire [7:0]    wd,
    input  wire          ce,
    input  wire [AW-1:0] ad,
    output reg  [DW-1:0] dout
);
    reg [DW-1:0] mem [0:(1<<AW)-1];
    always @(posedge clk) begin
        if (we) mem[wa] <= wd[DW-1:0];
        if (ce) dout <= mem[ad];
    end
endmodule
