// as gb.sdc, for the 720x480 build: 27 MHz pixel clock, 135 MHz serializer
create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {sys_clk}]
create_clock -name clk_sys -period 29.630 -waveform {0 14.815} [get_nets {clk_sys}]
create_clock -name clk_x5 -period 7.407 -waveform {0 3.704} [get_nets {clk_x5}]
create_clock -name clk_pixel -period 37.037 -waveform {0 18.518} [get_nets {clk_pixel}]
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {spi_sck}]
set_clock_groups -asynchronous -group [get_clocks {clk_sys}] -group [get_clocks {clk_pixel clk_x5}] -group [get_clocks {clk_spi}] -group [get_clocks {clk_osc}]
// The one path that does not fit half a period (about 16.4 ns of 14.8): from the
// picture unit's LCD control register, written on the falling edge, to the CPU's
// temporary address register, written on the rising edge. The register changes
// only in a machine cycle with the clock enable (ce_cpu), and the CPU takes new
// data only with that enable too (GBse.v: tmpaddr is held unless clken), whose
// next rising edge is at least three and a half clk_sys periods later
// (ce_gen.sv: one clock in eight, in four at double speed). Two periods are
// allowed for here.
set_multicycle_path -setup -end 2 -from [get_regs {u_soc/u_gb/video/lcdc_*}] -to [get_regs {u_soc/u_gb/cpu/u0/ghdl_n1803_*}]
set_multicycle_path -hold -end 1 -from [get_regs {u_soc/u_gb/video/lcdc_*}] -to [get_regs {u_soc/u_gb/cpu/u0/ghdl_n1803_*}]
// the worst paths of the machine and picture clocks, for the report
report_timing -setup -from_clock [get_clocks {clk_sys}] -to_clock [get_clocks {clk_sys}] -max_paths 40 -max_common_paths 1
report_timing -setup -from_clock [get_clocks {clk_pixel}] -to_clock [get_clocks {clk_pixel}] -max_paths 20 -max_common_paths 1
