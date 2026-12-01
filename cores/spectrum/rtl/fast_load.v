// "Loading: Fast" for the 48K machine. GPL-3.0-or-later, like the core.
// Idle while the setting is Slow.
//
// The ROM's block loader (LD-BYTES) is stood in for: when the processor
// fetches an instruction at its entry (0x0556, or 0x0562 for programs that do
// the first instructions themselves) and the tape player has a block that has
// not started to play, it is sent into a short routine (tools/trap_rom.py)
// that exists only while it runs. The routine reads the block from two ports
// and puts it into memory, at the machine's normal speed. Interrupts are held
// off meanwhile. Programs with their own tape routines get the tape's pulses,
// which play as in Slow. No clock, clock enable or memory timing is changed.
module fast_load (
   input	 clk,
   input	 reset,		// machine reset

   input	 fast,		// the setting

   // processor bus
   input [15:0]	 addr,
   input	 m1,		// opcode fetch
   input	 io_rd,

   // tape player
   input	 tape_armed,	// a block can be taken now
   input	 trap_valid,
   input	 trap_end,
   input [7:0]	 trap_byte,
   output reg	 trap = 1'b0,	// the routine is running
   output	 trap_pop,	// the byte has been read

   // ROM and port overrides
   output	 rom_sel,
   output [7:0]	 rom_data,
   output	 port_sel,
   output [7:0]	 port_data
);

`include "trap_rom.vh"

localparam [15:0] LD_BYTES = 16'h0556;	// the loader's entry
localparam [15:0] LD_FLAG = 16'h0562;	// past its first instructions
localparam [8:0]  TRAP_PAGE = 9'h072;	// 0x3900-0x397f

wire in_page = addr[15:7] == TRAP_PAGE;
wire at_entry = addr == LD_BYTES || addr == LD_FLAG;

// ------------------------------- the trap ----------------------------------
reg old_m1;
always @(posedge clk) begin
   old_m1 <= m1;
   if(reset)
     trap <= 1'b0;
   else if(m1 && !old_m1)
     trap <= (at_entry && fast && tape_armed) || (trap && in_page);
end

// a JP into the routine at either entry, then the routine itself
wire [15:0] from_0 = addr - LD_BYTES;
wire [15:0] from_1 = addr - LD_FLAG;
wire	    jp_0 = from_0 < 16'd3;
wire	    jp_1 = from_1 < 16'd3;
wire [1:0]  jp_byte = jp_0 ? from_0[1:0] : from_1[1:0];
assign rom_sel = trap && (in_page || jp_0 || jp_1);
assign rom_data = in_page ? trap_rom(addr[6:0]) :
		  (jp_byte == 2'd0) ? 8'hc3 :
		  (jp_byte == 2'd1) ? (jp_0 ? 8'h00 : TRAP_FLAG) : 8'h39;

wire data_port = addr[7:0] == 8'hf5;
wire stat_port = addr[7:0] == 8'hf7;
assign port_sel = trap && io_rd && (data_port || stat_port);
assign port_data = data_port ? trap_byte : { 6'd0, trap_end, trap_valid };

wire data_rd = trap && io_rd && data_port;
reg  old_data_rd;
always @(posedge clk) old_data_rd <= data_rd;
assign trap_pop = old_data_rd && !data_rd;

endmodule
