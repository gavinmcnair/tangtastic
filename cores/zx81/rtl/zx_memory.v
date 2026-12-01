// SPDX-License-Identifier: GPL-2.0-or-later
// All memory of the machine, as block RAM. Every read takes one clock, like
// the altsyncram based dpram.v of the MiSTer core.
//
//   2000-3FFF  8K "low RAM"                     4 blocks
//   4000-7FFF  main 16K                         8 blocks
//   8000-BFFF  data 16K (32K and 48K packs)     8 blocks
//   C000-FFFF  top 16K (48K pack) or the        8 blocks, second read port
//              CHROMA81 colour RAM
//   ROM        8K ZX81 + 4K ZX80                6 blocks
//   QS CHRS    1K character board               1 block
module zx_memory #(
    parameter ROM_FILE = "gen/zx8x.hex"
) (
    input  wire        clk,

    input  wire [15:0] ram_addr,
    input  wire        ram_we,
    input  wire [7:0]  ram_d,
    output reg  [7:0]  ram_q,

    input  wire [13:0] col_addr,
    output reg  [7:0]  col_q,

    input  wire [13:0] rom_addr,
    output reg  [7:0]  rom_q,
    input  wire        rom_we,
    input  wire [13:0] rom_waddr,
    input  wire [7:0]  rom_d,

    input  wire [9:0]  qs_addr,
    output reg  [7:0]  qs_q,
    input  wire        qs_we,
    input  wire [9:0]  qs_waddr,
    input  wire [7:0]  qs_d
);
    reg [7:0] ram_low  [0:8191];
    reg [7:0] ram_main [0:16383];
    reg [7:0] ram_data [0:16383];
    reg [7:0] ram_top  [0:16383];

    wire sel_low  = ram_addr[15:13] == 3'b001;
    wire sel_main = ram_addr[15:14] == 2'b01;
    wire sel_data = ram_addr[15:14] == 2'b10;
    wire sel_top  = ram_addr[15:14] == 2'b11;

    reg [7:0] q_low, q_main, q_data, q_top;
    reg [2:0] sel_q;

    always @(posedge clk) begin
        if (ram_we && sel_low) ram_low[ram_addr[12:0]] <= ram_d;
        else q_low <= ram_low[ram_addr[12:0]];
    end
    always @(posedge clk) begin
        if (ram_we && sel_main) ram_main[ram_addr[13:0]] <= ram_d;
        else q_main <= ram_main[ram_addr[13:0]];
    end
    always @(posedge clk) begin
        if (ram_we && sel_data) ram_data[ram_addr[13:0]] <= ram_d;
        else q_data <= ram_data[ram_addr[13:0]];
    end
    // true dual port: the processor on one side, the colour fetch on the other
    always @(posedge clk) begin
        if (ram_we && sel_top) ram_top[ram_addr[13:0]] <= ram_d;
        else q_top <= ram_top[ram_addr[13:0]];
    end
    always @(posedge clk) col_q <= ram_top[col_addr];

    always @(posedge clk) sel_q <= ram_addr[15:13];

    always @* begin
        casez (sel_q)
            3'b001: ram_q = q_low;
            3'b01?: ram_q = q_main;
            3'b10?: ram_q = q_data;
            3'b11?: ram_q = q_top;
            default: ram_q = 8'hFF;
        endcase
    end

    // ROM: 0000-1FFF ZX81, 2000-2FFF ZX80
    reg [7:0] rom [0:12287];
    initial $readmemh(ROM_FILE, rom);
    always @(posedge clk) begin
        if (rom_we) rom[rom_waddr] <= rom_d;
        rom_q <= rom[rom_addr];
    end

    reg [7:0] qs_ram [0:1023];
    always @(posedge clk) begin
        if (qs_we) qs_ram[qs_waddr] <= qs_d;
        qs_q <= qs_ram[qs_addr];
    end

`ifdef SIMULATION
    // memory starts as the block RAM does: all zero
    integer i;
    initial begin
        for (i = 0; i < 8192; i = i + 1) ram_low[i] = 8'h00;
        for (i = 0; i < 16384; i = i + 1) begin
            ram_main[i] = 8'h00;
            ram_data[i] = 8'h00;
            ram_top[i] = 8'h00;
        end
        for (i = 0; i < 1024; i = i + 1) qs_ram[i] = 8'h00;
    end
`endif
endmodule
