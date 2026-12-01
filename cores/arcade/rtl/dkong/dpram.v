// Inferred replacement, in Verilog, for the Altera altsyncram wrapper "dpram"
// of the MiSTer Donkey Kong core (same module and ports): true dual port,
// registered reads. Unlike the original, whose ports show the new data while
// they write, a port keeps its last read while it writes (the "normal" write
// mode): the mode with the new data is one Gowin could not place for every
// instance. No part of the core looks at a port's output in the clock after it
// writes in a way that differs (the line buffer rewrites what it read).
// Written for this project.
// SPDX-License-Identifier: GPL-3.0-only
module dpram #(
    parameter addr_width_g = 8,
    parameter data_width_g = 8
) (
    input                          clock_a,
    input      [addr_width_g-1:0]  address_a,
    input      [data_width_g-1:0]  data_a,
    input                          enable_a,
    input                          wren_a,
    output reg [data_width_g-1:0]  q_a,

    input                          clock_b,
    input      [addr_width_g-1:0]  address_b,
    input      [data_width_g-1:0]  data_b,
    input                          enable_b,
    input                          wren_b,
    output reg [data_width_g-1:0]  q_b
);
    reg [data_width_g-1:0] ram [0:(1 << addr_width_g) - 1];

    // Every port is connected: patches/dkong gives the instances what the VHDL
    // port defaults gave them.
    always @(posedge clock_a)
        if (enable_a) begin
            if (wren_a)
                ram[address_a] <= data_a;
            else
                q_a <= ram[address_a];
        end

    always @(posedge clock_b)
        if (enable_b) begin
            if (wren_b)
                ram[address_b] <= data_b;
            else
                q_b <= ram[address_b];
        end
endmodule
