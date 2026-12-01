// Timing constraints of the MSX2+ core, rewritten for this port (upstream's file is
// upstream/fpga/tang20k.sdc). One statement per line: Gowin's SDC reader does not join
// lines ending in a backslash.
//
// Upstream's file had some forty false paths, multicycle paths and maximum delays, most
// of them over synchronous logic (for example "false" from clock_27m to the PSG, which is
// itself clocked by clk_27m). All of them are removed. What is left: the clock tree as
// built, the two asynchronous clocks, the SDRAM pins, and TWO exceptions, argued below.

// ---- clock tree: one PLL (108 MHz) and the two clock dividers behind it
create_clock -name clk_in -period 37.037 -waveform {0 18.518} [get_ports {ex_clk_27m}]
create_generated_clock -name clock_108m -source [get_ports {ex_clk_27m}] -master_clock clk_in -multiply_by 4 [get_pins {clk_main/rpll_inst/CLKOUT}]
create_generated_clock -name clock_27m -source [get_pins {clk_main/rpll_inst/CLKOUT}] -master_clock clock_108m -divide_by 4 [get_pins {div4/clkdiv_inst/CLKOUT}]
create_generated_clock -name clock_54m -source [get_pins {clk_main/rpll_inst/CLKOUT}] -master_clock clock_108m -divide_by 2 [get_pins {div2/clkdiv_inst/CLKOUT}]
// HDMI bit clock (second PLL, fed by clk_27m)
create_generated_clock -name clock_135m -source [get_pins {div4/clkdiv_inst/CLKOUT}] -master_clock clock_27m -multiply_by 5 [get_pins {vdp4/clk_135_inst/rpll_inst/CLKOUT}]

// ---- the two clocks that are not part of that tree
// HDMI audio: 44.1 kHz, made by rtl/clockdiv.v from clk_27m and used as a clock by the
// HDMI audio packet logic only.
create_clock -name clock_audio -period 22666.667 -waveform {0 11333.333} [get_nets {vdp4/clk_audio}]
// the SPI clock from the system controller (20 MHz)
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {spi_sck}]

// ---- SDRAM
// The chip's clock is clk_108m inverted by the pin's output DDR cell (rtl/memory.v), so
// its rising edge is half a cycle after the edge that launches command, address, mask and
// data, and it leaves the FPGA through the same kind of cell as they do. Gowin takes the
// clock at the port as ideal and does not add the way from the PLL through the cell to the
// pad, so that delay is written into the input and output delays: it is what Gowin reports
// in this design for a register in an I/O cell to its pad, the same kind of path,
// 6.19 ns slow and 3.90 ns fast from the PLL output. The same figures as ../pce.
//
// Memory times: Etron EM638325 data sheet Rev. 3.2, table 16, CAS latency 2, the slower
// of grades -6 and -7: tAC 6.5, tOH 2.5, tIS 1.5, tIH 1.0 ns (which die is in the package
// is not documented). NOT covered by these constraints: that data sheet's shortest clock
// period at CAS latency 2 is longer than the 9.26 ns used here. Upstream runs the memory
// this way, and CAS latency 3 does not fit the video chip's access cycle (README).
create_generated_clock -name clk_sdram -source [get_pins {clk_main/rpll_inst/CLKOUT}] -master_clock clock_108m -phase 180 [get_ports {O_sdram_clk}]

// Asynchronous groups. clk_spi meets the system only through mcu_spi's synchronisers.
// clock_audio: from it to clk_27m go two toggle bits through two-register synchronisers
// (packet_picker.sv, audio_clock_regeneration_packet.sv) and the sample words, which
// clk_27m reads only after it has seen the toggle; into it go only the sample words, and
// rtl/v9958_top.v now changes those at the falling edge of the audio clock, 11 us away
// from the rising edge that takes them (upstream changed them on every clk_27m cycle).
set_clock_groups -asynchronous -group [get_clocks {clk_spi}] -group [get_clocks {clock_audio}] -group [get_clocks {clk_in clock_27m clock_54m clock_108m clock_135m clk_sdram}]

// in: tAC + 6.19 and tOH + 3.90
set_input_delay -clock clk_sdram -max 12.69 [get_ports {IO_sdram_dq[*]}]
set_input_delay -clock clk_sdram -min 6.40 [get_ports {IO_sdram_dq[*]}]
// out: tIS - 6.19 and -(tIH + 3.90)
set_output_delay -clock clk_sdram -max -4.69 [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[*] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n O_sdram_cke IO_sdram_dq[*]}]
set_output_delay -clock clk_sdram -min -4.90 [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[*] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n O_sdram_cke IO_sdram_dq[*]}]

// TIMING EXCEPTION 1 of 2: SDRAM read data is taken on the SECOND clk_108m edge after the
// chip edge that drives it. READ is registered at a clk_108m edge e3; the chip takes it
// half a cycle later; with CAS latency 2 it drives the word after its next edge (e4 + half
// a cycle) and holds it until tOH after the one after. That word reaches the input
// register between e5 + 8 ns and e6 + 0.8 ns across the corners, so the edge that counts
// is e6, not e5. The register samples every edge and the controller uses the sample of e6
// (rtl/memory.v; sim/sdram_timing.sh fails the edges before and after). With only the
// setup line the hold check is the wanted one: what the next chip edge does to the bus
// must not reach the register before e6. No hold exception.
set_multicycle_path -setup -end 2 -from [get_ports {IO_sdram_dq[*]}] -to [get_clocks {clock_108m}]

// TIMING EXCEPTION 2 of 2: paths that start AND end inside the Z80 (cpu1).
// clk_54m runs the Z80, but every register in it, on either edge, is enabled only by
// clk_enable_3m6_54 (rising edge) or clk_falling_3m6_54 (falling edge): G80A/g80a.vhd
// gates each of its processes with one of the two, t80.vhd and t80_reg.vhd gate every
// process with CEN. The two come from the rising and the falling edge of clk_3m6, a
// flip-flop that toggles every 15 cycles of clk_108m (rtl/msx_top.v, div30_cnt), so two
// enabled edges are never less than 7 clk_54m cycles apart (WAIT only removes some). Two
// cycles are therefore far inside what the logic has. Gowin also turns part of the
// instruction decoder into a ROM in block RAM that is read on every clk_54m edge, with the
// instruction register as its address: its output settles one cycle after that register
// changed, still at least five cycles before the next register that can take it.
// NOT excepted, and timed in a single cycle (or half cycle): the two enables, DI, WAIT,
// INT and reset into the Z80, and everything from the Z80 to the rest of the machine.
set_multicycle_path -setup -end 2 -from [get_regs {cpu1/*_s*}] -to [get_regs {cpu1/*_s*}]
set_multicycle_path -hold -end 1 -from [get_regs {cpu1/*_s*}] -to [get_regs {cpu1/*_s*}]
set_multicycle_path -setup -end 2 -from [get_regs {cpu1/*_s*}] -to [get_pins {cpu1/u0/Regs/?*?/?*}]
set_multicycle_path -hold -end 1 -from [get_regs {cpu1/*_s*}] -to [get_pins {cpu1/u0/Regs/?*?/?*}]
set_multicycle_path -setup -end 2 -from [get_pins {cpu1/u0/*/DO*}] -to [get_regs {cpu1/*_s*}]
set_multicycle_path -hold -end 1 -from [get_pins {cpu1/u0/*/DO*}] -to [get_regs {cpu1/*_s*}]
set_multicycle_path -setup -end 2 -from [get_pins {cpu1/u0/*/DO*}] -to [get_pins {cpu1/u0/Regs/?*?/?*}]
set_multicycle_path -hold -end 1 -from [get_pins {cpu1/u0/*/DO*}] -to [get_pins {cpu1/u0/Regs/?*?/?*}]

// listed in the report: for tools/iocheck.py (each pin's registers in its I/O cell) and for
// tools/check_exceptions.py (what the two exceptions really cover)
report_timing -setup -max_paths 25 -max_common_paths 1
report_timing -hold -max_paths 25 -max_common_paths 1
report_timing -setup -to [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[*] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n O_sdram_cke IO_sdram_dq[*]}] -max_paths 60 -max_common_paths 1
report_timing -hold -to [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[*] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n O_sdram_cke IO_sdram_dq[*]}] -max_paths 60 -max_common_paths 1
report_timing -setup -from [get_regs {mem1/dq_oen*}] -max_paths 40 -max_common_paths 1
report_timing -setup -from [get_ports {IO_sdram_dq[*]}] -max_paths 40 -max_common_paths 1
report_timing -hold -from [get_ports {IO_sdram_dq[*]}] -max_paths 40 -max_common_paths 1
report_exceptions -setup -max_paths 200 -max_common_paths 1
