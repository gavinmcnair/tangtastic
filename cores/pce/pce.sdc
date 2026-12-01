# Timing constraints, from PCEHeroTN's pcehero.sdc. One statement per line:
# Gowin's SDC reader does not join lines ending in a backslash.

create_clock -name ex_clk_27m -period 37.037 -waveform {0 18.518} [get_ports {ex_clk_27m}]

# clk_ram = 27 * 16/5 = 86.4 MHz, and clk_sys = clk_ram / 2 = 43.2 MHz from a
# CLKDIV. They are phase-locked, so paths between them are timed normally.
create_generated_clock -name clk_ram -source [get_ports {ex_clk_27m}] -master_clock ex_clk_27m -multiply_by 16 -divide_by 5 [get_pins {clocks_inst/rpll_inst/CLKOUT}]
create_generated_clock -name clk_sys -source [get_pins {clocks_inst/rpll_inst/CLKOUT}] -master_clock clk_ram -divide_by 2 [get_pins {clocks_inst/clkdiv_inst/CLKOUT}]

# HDMI: clk_pixel_x5 = clk_sys * 10/3 = 144 MHz, clk_pixel = 28.8 MHz
create_generated_clock -name clk_pixel_x5 -source [get_pins {clocks_inst/clkdiv_inst/CLKOUT}] -master_clock clk_sys -multiply_by 10 -divide_by 3 [get_pins {clocks_inst/rpll_hdmi/CLKOUT}]
create_generated_clock -name clk_pixel -source [get_pins {clocks_inst/rpll_hdmi/CLKOUT}] -master_clock clk_pixel_x5 -divide_by 5 [get_pins {clocks_inst/clkdiv_pixel/CLKOUT}]

# SDRAM chip clock: made by the output DDR cell as clk_ram inverted, so its
# rising edge is 180 degrees after the edge that launches address, command and
# data. Gowin times the clock at the port as ideal: it does not add the way from
# the PLL through the cell to the pad, so that delay is written into the input
# and output delays below. It is the delay Gowin itself reports for a register
# in an I/O cell to its pad, the same kind of path: 6.19 ns slow, 3.90 ns fast,
# from the PLL output.
#
# Memory times: Etron EM638325 data sheet Rev. 3.2, table 16, CAS latency 2,
# the slower of grades -6 and -7: tAC 6.5, tOH 2.5, tIS 1.5, tIH 1.0 ns (which
# die is in the package is not documented).
create_generated_clock -name clk_ram_sdram -source [get_pins {clocks_inst/rpll_inst/CLKOUT}] -master_clock clk_ram -phase 180 [get_ports {O_sdram_clk}]
# in: tAC + 6.19 and tOH + 3.90
set_input_delay -clock clk_ram_sdram -max 12.69 [get_ports {IO_sdram_dq[*]}]
set_input_delay -clock clk_ram_sdram -min 6.40 [get_ports {IO_sdram_dq[*]}]
# out: tIS - 6.19 and -(tIH + 3.90)
set_output_delay -clock clk_ram_sdram -max -4.69 [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[*] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n O_sdram_cke IO_sdram_dq[*]}]
set_output_delay -clock clk_ram_sdram -min -4.90 [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[*] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n O_sdram_cke IO_sdram_dq[*]}]

# TIMING EXCEPTION 1 of 2: SDRAM read data is taken on the SECOND clk_ram edge
# after the chip edge that drives it, not the first (RD_EDGE = 3 in
# pce_sdram_bank2). READ leaves on edge 0, the chip samples it half a cycle
# later and, with CAS latency 2, drives the word after its next edge (edge 0 +
# 17.4 ns, at the input register by + 30.1 ns in the slow corner); edge 2
# (+ 23.1 ns) is before that and the controller uses the sample of edge 3
# (+ 34.7 ns). With only this line the hold check is the one wanted: what the
# next chip edge does to the bus must not reach the register before edge 3, that
# is, the sample falls inside the time the data sheet promises the word. No
# "-hold" exception: the one this project had before (-hold -end 1) moved that
# check two cycles away, so the end of the data was never checked. (With a burst
# of 1 nothing else drives the bus after the word anyway.)
set_multicycle_path -setup -end 2 -from [get_ports {IO_sdram_dq[*]}] -to [get_clocks {clk_ram}]

# Listed in the report for variants/iocheck.py, which checks that each pin's
# registers are in its I/O cell.
report_timing -setup -to [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[*] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n O_sdram_cke IO_sdram_dq[*]}] -max_paths 60 -max_common_paths 1
report_timing -hold -to [get_ports {O_sdram_addr[*] O_sdram_ba[*] O_sdram_dqm[*] O_sdram_ras_n O_sdram_cas_n O_sdram_wen_n O_sdram_cke IO_sdram_dq[*]}] -max_paths 60 -max_common_paths 1
report_timing -setup -from [get_regs {bank2/dq_oen*}] -max_paths 40 -max_common_paths 1
report_timing -setup -from [get_ports {IO_sdram_dq[*]}] -max_paths 40 -max_common_paths 1
report_timing -hold -from [get_ports {IO_sdram_dq[*]}] -max_paths 40 -max_common_paths 1

# TIMING EXCEPTION 2 of 2: the HDMI serialisers' RESET. It is asserted from
# configuration, for 128 pixel clocks more once the clocks run, and released
# once; nothing in the picture depends on the edge it is seen on (the
# serialisers load on PCLK). Upstream leaves this path failing by 0.2 ns.
set_false_path -to [get_pins {serializer_inst/gwSer*/RESET}]

# clk_audio: a phase accumulator's top bit in clk_pixel, averaging 48 kHz.
create_clock -name clk_audio -period 20833.333 [get_nets {clk_audio}]

# the SPI clock from the Pico (20 MHz)
create_clock -name mcu_clk -period 50 -waveform {0 25} [get_ports {spi_sck}]

# Asynchronous groups. Crossings between them are handled in the RTL (toggle
# synchronisers, a line buffer the two sides never share, mcu_spi's own
# handshake) with one exception inherited from upstream: the audio samples go
# from clk_sys to clk_pixel unsynchronised (at worst one noisy sample).
set_clock_groups -asynchronous -group [get_clocks {clk_sys clk_ram clk_ram_sdram}] -group [get_clocks {clk_pixel clk_pixel_x5}] -group [get_clocks {ex_clk_27m}] -group [get_clocks {clk_audio}] -group [get_clocks {mcu_clk}]
