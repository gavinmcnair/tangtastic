// 27 MHz crystal; the serial and pixel clocks derived from it
create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {clk}]
create_clock -name clk_x5 -period 2.694 -waveform {0 1.347} [get_nets {clk_x5}]
create_clock -name clk_pixel -period 13.468 -waveform {0 6.734} [get_nets {clk_pixel}]
// the SPI clock from the Pico (20 MHz)
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {spi_sck}]
set_clock_groups -asynchronous -group [get_clocks {clk_spi}] -group [get_clocks {clk_pixel clk_x5}] -group [get_clocks {clk_osc}]
