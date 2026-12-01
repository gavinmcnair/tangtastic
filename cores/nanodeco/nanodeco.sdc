// Timing constraints for the Data East core. One statement per line: Gowin's
// SDC reader does not join lines. No timing exceptions.
create_clock -name sys_clk -period 37.037 -waveform {0 18.518} [get_ports {sys_clk}]
// 27 * 16/9 = 48 MHz, the whole game and the SDRAM controller
create_generated_clock -name clk48 -source [get_ports {sys_clk}] -master_clock sys_clk -multiply_by 16 -divide_by 9 [get_pins {u_pll/u_pll_game/CLKOUT}]
// HDMI: 126 MHz and its fifth, 25.2 MHz
create_generated_clock -name clk_tmds -source [get_ports {sys_clk}] -master_clock sys_clk -multiply_by 14 -divide_by 3 [get_pins {u_pll/u_pll_hdmi/CLKOUT}]
create_generated_clock -name clk_pix -source [get_pins {u_pll/u_pll_hdmi/CLKOUT}] -master_clock clk_tmds -divide_by 5 [get_pins {u_pll/u_div5/CLKOUT}]
// the SPI clock from the system controller (20 MHz)
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {spi_sck}]
// Only the pins that carry logic are named: the upper 16 data bits, DQM[3:2]
// and CKE are constants, and Gowin 1.9.11.03 stops with a C++ error when a
// constraint names such a port.
// SDRAM chip clock: clk48 inverted by the clock pin's output DDR cell, so the
// chip's rising edge is the falling edge of clk48, where the read data is taken
// (upstream jtframe_sdram64 patch, dq_neg). Gowin times the clock at the port
// as ideal, so the way from the PLL through the cell to the pad is written into
// the delays: the figures of pce/pce.sdc of this project, which uses the same
// cell (6.19 ns slow, 3.90 ns fast, Gowin's own numbers for a register in an
// I/O cell to its pad), with the Etron EM638325 CAS latency 2 times tAC 6.5,
// tOH 2.5, tIS 1.5, tIH 1.0 ns.
create_generated_clock -name clk48_sdram -source [get_pins {u_pll/u_pll_game/CLKOUT}] -master_clock clk48 -phase 180 [get_ports {O_sdram_clk}]
set_input_delay -clock clk48_sdram -max 12.69 [get_ports {IO_sdram_dq[0] IO_sdram_dq[1] IO_sdram_dq[2] IO_sdram_dq[3] IO_sdram_dq[4] IO_sdram_dq[5] IO_sdram_dq[6] IO_sdram_dq[7] IO_sdram_dq[8] IO_sdram_dq[9] IO_sdram_dq[10] IO_sdram_dq[11] IO_sdram_dq[12] IO_sdram_dq[13] IO_sdram_dq[14] IO_sdram_dq[15]}]
set_input_delay -clock clk48_sdram -min 6.40 [get_ports {IO_sdram_dq[0] IO_sdram_dq[1] IO_sdram_dq[2] IO_sdram_dq[3] IO_sdram_dq[4] IO_sdram_dq[5] IO_sdram_dq[6] IO_sdram_dq[7] IO_sdram_dq[8] IO_sdram_dq[9] IO_sdram_dq[10] IO_sdram_dq[11] IO_sdram_dq[12] IO_sdram_dq[13] IO_sdram_dq[14] IO_sdram_dq[15]}]
set_output_delay -clock clk48_sdram -max -4.69 [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[0] O_sdram_dqm[1] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n IO_sdram_dq[0] IO_sdram_dq[1] IO_sdram_dq[2] IO_sdram_dq[3] IO_sdram_dq[4] IO_sdram_dq[5] IO_sdram_dq[6] IO_sdram_dq[7] IO_sdram_dq[8] IO_sdram_dq[9] IO_sdram_dq[10] IO_sdram_dq[11] IO_sdram_dq[12] IO_sdram_dq[13] IO_sdram_dq[14] IO_sdram_dq[15]}]
set_output_delay -clock clk48_sdram -min -4.90 [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[0] O_sdram_dqm[1] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n IO_sdram_dq[0] IO_sdram_dq[1] IO_sdram_dq[2] IO_sdram_dq[3] IO_sdram_dq[4] IO_sdram_dq[5] IO_sdram_dq[6] IO_sdram_dq[7] IO_sdram_dq[8] IO_sdram_dq[9] IO_sdram_dq[10] IO_sdram_dq[11] IO_sdram_dq[12] IO_sdram_dq[13] IO_sdram_dq[14] IO_sdram_dq[15]}]
// The domains meet through the dual clock line buffer and overlay buffer, the
// toggle synchronisers (frame, sound sample), two stage synchronisers (status,
// progress, overlay on, HDMI reset) and mcu_spi's own handshake.
set_clock_groups -asynchronous -group [get_clocks {clk48 clk48_sdram}] -group [get_clocks {clk_pix}] -group [get_clocks {clk_tmds}] -group [get_clocks {clk_spi}] -group [get_clocks {sys_clk}]
report_timing -setup -to [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[0] O_sdram_dqm[1] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n IO_sdram_dq[0] IO_sdram_dq[1] IO_sdram_dq[2] IO_sdram_dq[3] IO_sdram_dq[4] IO_sdram_dq[5] IO_sdram_dq[6] IO_sdram_dq[7] IO_sdram_dq[8] IO_sdram_dq[9] IO_sdram_dq[10] IO_sdram_dq[11] IO_sdram_dq[12] IO_sdram_dq[13] IO_sdram_dq[14] IO_sdram_dq[15]}] -max_paths 40 -max_common_paths 1
report_timing -hold -to [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[0] O_sdram_dqm[1] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n IO_sdram_dq[0] IO_sdram_dq[1] IO_sdram_dq[2] IO_sdram_dq[3] IO_sdram_dq[4] IO_sdram_dq[5] IO_sdram_dq[6] IO_sdram_dq[7] IO_sdram_dq[8] IO_sdram_dq[9] IO_sdram_dq[10] IO_sdram_dq[11] IO_sdram_dq[12] IO_sdram_dq[13] IO_sdram_dq[14] IO_sdram_dq[15]}] -max_paths 40 -max_common_paths 1
report_timing -setup -from [get_ports {IO_sdram_dq[0] IO_sdram_dq[1] IO_sdram_dq[2] IO_sdram_dq[3] IO_sdram_dq[4] IO_sdram_dq[5] IO_sdram_dq[6] IO_sdram_dq[7] IO_sdram_dq[8] IO_sdram_dq[9] IO_sdram_dq[10] IO_sdram_dq[11] IO_sdram_dq[12] IO_sdram_dq[13] IO_sdram_dq[14] IO_sdram_dq[15]}] -max_paths 20 -max_common_paths 1
report_timing -hold -from [get_ports {IO_sdram_dq[0] IO_sdram_dq[1] IO_sdram_dq[2] IO_sdram_dq[3] IO_sdram_dq[4] IO_sdram_dq[5] IO_sdram_dq[6] IO_sdram_dq[7] IO_sdram_dq[8] IO_sdram_dq[9] IO_sdram_dq[10] IO_sdram_dq[11] IO_sdram_dq[12] IO_sdram_dq[13] IO_sdram_dq[14] IO_sdram_dq[15]}] -max_paths 20 -max_common_paths 1
report_timing -setup -from_clock [get_clocks {clk48}] -to_clock [get_clocks {clk48}] -max_paths 50 -max_common_paths 1
