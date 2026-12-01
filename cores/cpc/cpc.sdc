// Timing constraints of our build (replaces upstream's TangCPC.sdc).

// 27 MHz crystal, the two PLLs and the divider behind it
create_clock -name clk_in -period 37.037 -waveform {0 18.518} [get_ports {clk}]
create_generated_clock -name clk96 -source [get_ports {clk}] -master_clock clk_in -multiply_by 32 -divide_by 9 [get_pins {pll_flash_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk160 -source [get_pins {pll_flash_inst/rpll_inst/CLKOUT}] -master_clock clk96 -multiply_by 5 -divide_by 3 [get_pins {pll_hdmi_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk32 -source [get_pins {pll_hdmi_inst/rpll_inst/CLKOUT}] -master_clock clk160 -divide_by 5 [get_pins {clkdiv_inst/clkdiv_inst_s0/CLKOUT}]
// inverted system clock: the half-period steps of the 15 kHz RGB output
create_generated_clock -name clk32_n -source [get_pins {clkdiv_inst/clkdiv_inst_s0/CLKOUT}] -master_clock clk32 -divide_by 1 -invert [get_nets {clk32_n}]

// the SPI clock from the Pico (20 MHz)
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {m0s_3}]
// SPI and system clock are unrelated; bytes cross through a toggle and synchronisers (mcu_spi)
set_clock_groups -asynchronous -group [get_clocks {clk_spi}] -group [get_clocks {clk32 clk32_n clk96 clk160 clk_in}]

// system clock <-> flash clock. All the crossings, checked in the source:
//   to the flash:  por -> por_fs, flash_cs -> csD (both two flip-flops), flash_addr
//                  (set with flash_cs, used eight flash cycles later or more)
//   from it:       busy, ready (two flip-flops), dout (read only after busy has fallen)
set_false_path -from [get_clocks {clk32}] -to [get_clocks {clk96}]
set_false_path -from [get_clocks {clk96}] -to [get_clocks {clk32}]

// HDMI serialisers' asynchronous reset: it comes from a clk32 register (the
// frame alignment, hdmi.sv), and the clock divider delays clk32 by 2.3 ns, so it
// cannot meet the FALLING edge of clk160 3.1 ns after the nominal edge. Measured
// with the check in: 1.2 ns late on all three serialisers, within 0.01 ns of
// each other (about 1.5 ns in the final placement). The following rising edge is
// still checked and met with 1.6 ns to spare. The circuit is upstream's (and
// MiSTeryNano's), unchanged.
set_false_path -from [get_clocks {clk32}] -fall_to [get_clocks {clk160}]
