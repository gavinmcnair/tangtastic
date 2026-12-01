// 27 MHz crystal and the clocks the two PLLs make from it
create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {clk}]
create_clock -name clk_sys -period 15.432 -waveform {0 7.716} [get_nets {clk_sys}]
create_clock -name clk_x5 -period 2.694 -waveform {0 1.347} [get_nets {clk_x5}]
create_clock -name clk_pixel -period 13.468 -waveform {0 6.734} [get_nets {clk_pixel}]
// the SPI clock from the Pico (20 MHz)
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {spi_sck}]
// the system and pixel clocks meet only through synchronisers, mailboxes and
// the two-clock frame store
set_clock_groups -asynchronous -group [get_clocks {clk_spi}] -group [get_clocks {clk_sys}] -group [get_clocks {clk_pixel clk_x5}] -group [get_clocks {clk_osc}]
// The Z80's registers all change only on its clock enable, which comes every
// 15th console phase (more than 17 clocks apart), including the NMI edge
// detector (patches/0003). A path from one Z80 register to another therefore
// has far longer than one clock; two are claimed. Paths into the Z80 from
// outside it and out of it keep the single clock.
//
// "*" does not cross a level of hierarchy here, so each level is named: the
// bus wrapper (z80_inst), the CPU (u0) and its register file (u0/Regs, which
// is distributed RAM and is reached by pin).
set_multicycle_path -setup -end 2 -from [get_regs {machine/core/sms/z80_inst/*}] -to [get_regs {machine/core/sms/z80_inst/*}]
set_multicycle_path -hold -end 1 -from [get_regs {machine/core/sms/z80_inst/*}] -to [get_regs {machine/core/sms/z80_inst/*}]
set_multicycle_path -setup -end 2 -from [get_regs {machine/core/sms/z80_inst/*}] -to [get_regs {machine/core/sms/z80_inst/u0/*}]
set_multicycle_path -hold -end 1 -from [get_regs {machine/core/sms/z80_inst/*}] -to [get_regs {machine/core/sms/z80_inst/u0/*}]
set_multicycle_path -setup -end 2 -from [get_regs {machine/core/sms/z80_inst/*}] -to [get_pins {machine/core/sms/z80_inst/u0/Regs/*/*}]
set_multicycle_path -hold -end 1 -from [get_regs {machine/core/sms/z80_inst/*}] -to [get_pins {machine/core/sms/z80_inst/u0/Regs/*/*}]
set_multicycle_path -setup -end 2 -from [get_regs {machine/core/sms/z80_inst/u0/*}] -to [get_regs {machine/core/sms/z80_inst/*}]
set_multicycle_path -hold -end 1 -from [get_regs {machine/core/sms/z80_inst/u0/*}] -to [get_regs {machine/core/sms/z80_inst/*}]
set_multicycle_path -setup -end 2 -from [get_regs {machine/core/sms/z80_inst/u0/*}] -to [get_regs {machine/core/sms/z80_inst/u0/*}]
set_multicycle_path -hold -end 1 -from [get_regs {machine/core/sms/z80_inst/u0/*}] -to [get_regs {machine/core/sms/z80_inst/u0/*}]
set_multicycle_path -setup -end 2 -from [get_regs {machine/core/sms/z80_inst/u0/*}] -to [get_pins {machine/core/sms/z80_inst/u0/Regs/*/*}]
set_multicycle_path -hold -end 1 -from [get_regs {machine/core/sms/z80_inst/u0/*}] -to [get_pins {machine/core/sms/z80_inst/u0/Regs/*/*}]
