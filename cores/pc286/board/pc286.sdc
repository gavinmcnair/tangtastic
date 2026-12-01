# Clocks of the 286 PC (from 286-on-tang-nano20k's tang_nano_20k.sdc, with the
# companion's SPI clock added).
create_clock -name clk27 -period 37.037 [get_ports {clk27}]

# HDMI: 126 MHz serializer clock, 25.2 MHz pixel clock
create_clock -name clk_5x -period 7.936 [get_nets {clk_5x}]
create_clock -name clk_pix -period 39.682 -waveform {0 19.841} [get_pins {clkdiv_hdmi/CLKOUT}]

# 97.2 MHz, the common source of the CPU clock (/4, 24.3 MHz) and the SDRAM clock (/2).
# Generated clocks, so that the crossing between the two is analysed.
create_clock -name clk_fast -period 10.288 [get_pins {pll_core/rpll_inst/CLKOUT}]
create_generated_clock -name clk_cpu -source [get_pins {pll_core/rpll_inst/CLKOUT}] -divide_by 4 [get_pins {clkdiv_cpu/CLKOUT}]
create_generated_clock -name clk_mem -source [get_pins {pll_core/rpll_inst/CLKOUT}] -divide_by 2 [get_pins {clkdiv_mem/CLKOUT}]

# the companion's SPI clock (20 MHz)
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {spi_sck}]

# Crossings between these groups are synchronised or go through a two-clock block RAM
# (video line buffers, palette, overlay buffer; sound by a toggle; SPI bytes by mcu_spi).
set_clock_groups -asynchronous -group [get_clocks {clk27}] -group [get_clocks {clk_pix clk_5x}] -group [get_clocks {clk_fast clk_cpu clk_mem}] -group [get_clocks {clk_spi}]

report_timing -setup -from_clock [get_clocks {clk_cpu}] -to_clock [get_clocks {clk_cpu}] -max_paths 30
report_timing -setup -from_clock [get_clocks {clk_cpu}] -to_clock [get_clocks {clk_mem}] -max_paths 20
report_timing -setup -from_clock [get_clocks {clk_mem}] -to_clock [get_clocks {clk_cpu}] -max_paths 20
report_timing -setup -from_clock [get_clocks {clk_pix}] -to_clock [get_clocks {clk_pix}] -max_paths 20
