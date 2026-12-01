// upstream's one constraint
create_clock -name clk_hdmi -period 7.1 -waveform {0 3.55} [get_nets {clk_pixel_x5}] -add
// added here, so that the report is about real paths. Upstream leaves these to
// the tool's 100 MHz default and reports 72 violations, all between clocks
// that are not related:
// the machine's clock, a fifth of the HDMI bit clock (28.35 MHz)
create_generated_clock -name clk_sys -source [get_nets {clk_pixel_x5}] -divide_by 5 [get_pins {clkdiv_inst/CLKOUT}]
// the SPI clock from the Pico (20 MHz); mcu_spi.v hands its bytes across
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {mcu_clk}]
// the 48 kHz audio clock, made by a flip-flop and sampled as data
create_clock -name clk_audio -period 20833 -waveform {0 10416} [get_nets {clk_audio}]
set_clock_groups -asynchronous -group [get_clocks {clk_sys clk_hdmi}] -group [get_clocks {clk_spi}] -group [get_clocks {clk_audio}]
// TIMING EXCEPTION (the only one): the HDMI serialisers' RESET, driven by
// video_analyzer's vreset. Upstream's own path (its release build misses it by
// about 0.5 ns too): the pulse comes only when the analyser first locks to, or
// sees a change in, the machine's video timing, never during steady display.
set_false_path -to [get_pins {hdmi/serializer/gwSer*/RESET}]
