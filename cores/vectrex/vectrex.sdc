// 27 MHz crystal and the clocks the two PLLs make from it
create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {clk}]
create_clock -name clk_core -period 41.152 -waveform {0 20.576} [get_nets {clk_core}]
create_clock -name clk_mem -period 20.576 -waveform {0 10.288} [get_nets {clk_mem}]
create_clock -name clk_x5 -period 2.694 -waveform {0 1.347} [get_nets {clk_x5}]
create_clock -name clk_pixel -period 13.468 -waveform {0 6.734} [get_nets {clk_pixel}]
// the SPI clock from the Pico (20 MHz)
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {spi_sck}]
// The domains meet only through synchronised toggles, whose data stand still
// until the next toggle, and through the two-clock line buffer: no path between
// them is timed.
set_clock_groups -asynchronous -group [get_clocks {clk_spi}] -group [get_clocks {clk_core}] -group [get_clocks {clk_mem}] -group [get_clocks {clk_pixel clk_x5}] -group [get_clocks {clk_osc}]
// The SDRAM pins. These delays make Gowin time the paths between the pins and
// their registers, so that the report shows how long they are and
// tools/iocheck.py can see that each pin's registers are in its own I/O cell.
// THEY ARE NOT A FULL MODEL OF THE MEMORY'S TIMING (no pad or clock-pin delay):
// the margins of the 135 degree chip clock are worked out in README.md.
// Input: the memory's data as seen from clk_mem. Chip clock 7.7 ns late, access
// time up to 6.0 ns: valid 13.7 ns after the launching edge; with 2.5 ns output
// hold it stays until 10.2 ns after the capturing edge. DO NOT set the minimum
// to 0: Gowin 1.9.11.03 then "repairs" a hold fault into the input register and
// its router crashes (segmentation fault in buildDffDNetForHold, 2026-11-28).
set_input_delay -clock clk_mem -max 13.7 [get_ports {IO_sdram_dq[*]}]
set_input_delay -clock clk_mem -min 10.2 [get_ports {IO_sdram_dq[*]}]
// Output: zero on purpose, for the report only.
set_output_delay -clock clk_mem 0 [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[*] O_sdram_cs_n O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n IO_sdram_dq[*]}]
report_timing -setup -to [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[*] O_sdram_cs_n O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n IO_sdram_dq[*]}] -max_paths 120 -max_common_paths 1
report_timing -setup -from [get_regs {machine/memory/dq_oen*}] -max_paths 40 -max_common_paths 1
report_timing -setup -from [get_ports {IO_sdram_dq[*]}] -max_paths 40 -max_common_paths 1
