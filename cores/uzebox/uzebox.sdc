// Uzebox core timing constraints (Gowin). Clocks as UzeTang's uzetang.sdc
// (defined on the PLL / CLKDIV output pins), plus the Companion's SPI clock
// and the audio clock.
create_clock -name sys_clk  -period 37.037 -waveform {0 18.518} [get_ports {sys_clk}]
create_clock -name clk_tmds -period 7.407  -waveform {0 3.703}  [get_pins {pll_a/CLKOUT}]
create_clock -name clk_pix  -period 37.037 -waveform {0 18.518} [get_pins {pix_div/CLKOUT}]
create_clock -name clk_cpu  -period 34.858 -waveform {0 17.429} [get_pins {pll_b/CLKOUTD}]
// the SPI clock from the Pico (20 MHz)
create_clock -name clk_spi  -period 50 -waveform {0 25} [get_ports {spi_sck}]
// 48 kHz: aud_acc/clk_audio of uzebox_hdmi.v, a register of the pixel clock used
// as the clock of the encoder's sample registers (Gowin names the net after
// aud_acc[0]; left alone it is timed as an unrelated 100 MHz clock). Timing
// exception, argued: the sample words change on the falling edge of this clock,
// half a period (10 us) before the rising edge that takes them, and the encoder
// brings them back to the pixel clock through its own toggle handshake.
create_clock -name clk_audio -period 20833 -waveform {0 10416} [get_nets {machine/sys/hdmi_out/aud_acc[0]}]

// The domains meet through the dual clock line buffer and overlay buffer,
// synchronisers (frame toggle, sound toggle, video shown, overlay on), settings
// that stand still, and the audio words above.
set_clock_groups -asynchronous -group [get_clocks {clk_cpu}] -group [get_clocks {clk_pix}] -group [get_clocks {clk_tmds}] -group [get_clocks {clk_spi}] -group [get_clocks {clk_audio}] -group [get_clocks {sys_clk}]
