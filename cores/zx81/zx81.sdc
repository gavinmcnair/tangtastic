// 27 MHz crystal and the three clocks made from it
create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {clk}]
create_clock -name clk_x5 -period 2.694 -waveform {0 1.347} [get_nets {clk_x5}]
create_clock -name clk_pixel -period 13.468 -waveform {0 6.734} [get_nets {clk_pixel}]
// 27 MHz * 27 / 14 = 52.07 MHz: machine, Companion, SD card, SDRAM
create_clock -name clk_sys -period 19.204 -waveform {0 9.602} [get_nets {clk_sys}]
// the SPI clock from the Pico (20 MHz)
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {spi_sck}]
// 48 kHz, made from the pixel clock and handed to the HDMI packet logic
create_clock -name clk_audio -period 20833.333 -waveform {0 10416.666} [get_nets {clk_audio}]
// crossings between these are by toggles, synchronisers and values that are
// held still while the other side looks
set_clock_groups -asynchronous -group [get_clocks {clk_spi}] -group [get_clocks {clk_sys}] -group [get_clocks {clk_pixel clk_x5}] -group [get_clocks {clk_audio}] -group [get_clocks {clk_osc}]
