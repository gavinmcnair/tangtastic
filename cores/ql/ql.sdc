// Sinclair QL timing constraints (Gowin).
create_clock -name clk_27m -period 37.037 [get_ports {clk_27m}]
create_clock -name clk_sys -period 20.833 -waveform {0 10.416} [get_pins {div_sys/CLKOUT}]
create_clock -name clk_x5 -period 2.694 -waveform {0 1.347} [get_pins {pll_hdmi/rpll_inst/CLKOUT}]
create_clock -name clk_hdmi -period 13.468 -waveform {0 6.734} [get_pins {div_hdmi/CLKOUT}]
// as NanoQL: the SDRAM clock pin
create_clock -name clk_sdram -period 20.833 -waveform {0 10.417} [get_ports {O_sdram_clk}] -add
// the system's SPI clock, 20 MHz
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {spi_sck}]

// 48 kHz: clk_audio of ql_hdmi_audio.sv, a register of the pixel clock used as
// the clock of the encoder's sample registers. Timing exception, argued: the
// sample changes as this clock falls, 10 us before the edge that takes it, and
// the encoder brings it back to the pixel clock through its own handshake.
create_clock -name clk_audio -period 20833 -waveform {0 10416} [get_nets {hdmi_out/clk_audio}]

// The domains meet through toggle and two-flip-flop synchronisers (line
// requests, line ready, audio), dual clock RAMs (line buffer, overlay) and
// settings that stand still.
set_clock_groups -asynchronous -group [get_clocks {clk_sys clk_sdram}] -group [get_clocks {clk_hdmi clk_x5}] -group [get_clocks {clk_spi}] -group [get_clocks {clk_audio}] -group [get_clocks {clk_27m}]
