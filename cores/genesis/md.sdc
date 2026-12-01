// Clocks, from Gen Thang's mdtang.sdc with the companion's SPI clock added
create_clock -name sys_clk -period 37.037 -waveform {0 18.5} [get_ports {clk}]        // 27 MHz crystal
create_clock -name clk_sys -period 18.518 -waveform {0 9.26} [get_nets {clk_sys}]     // 54 MHz console master
create_generated_clock -name clk_z80 -source [get_nets {clk_sys}] -divide_by 2 [get_nets {clk_z80}]  // 27 MHz
create_clock -name hclk5  -period 2.6936 -waveform {0 1.347} [get_nets {hclk5}]       // 371.25 MHz
create_generated_clock -name hclk -source [get_nets {hclk5}] -master_clock hclk5 -divide_by 5 [get_nets {hclk}]  // 74.25 MHz
// the SPI clock from the companion (20 MHz)
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {spi_sck}]

// console and screen meet only through the two-clock line memory and synchronisers;
// SPI bytes cross into clk_z80 through mcu_spi's strobe
set_clock_groups -asynchronous -group [get_clocks {clk_sys clk_z80}] -group [get_clocks {hclk hclk5}] -group [get_clocks {clk_spi}]

// TIMING EXCEPTION (upstream): Z80 to 68K side, the Z80 acts on enables 2 or more
// clk_sys cycles wide, so these paths have 4 clk_sys cycles. It also covers this
// port's own crossings from clk_z80, each of which goes straight into a clk_sys
// register (see md_machine.sv).
set_multicycle_path 4 -end -setup -from [get_clocks {clk_z80}] -to [get_clocks {clk_sys}]
set_multicycle_path 3 -end -hold -from [get_clocks {clk_z80}] -to [get_clocks {clk_sys}]

// TIMING EXCEPTION (upstream): JT12's phase increment register captures only on
// FM_CLKEN-derived enables, once every seven clk_sys cycles.
set_multicycle_path 7 -setup -to [get_cells {machine/megadrive/fm/u_jt12/u_pg/phinc_II*}]
set_multicycle_path 6 -hold  -to [get_cells {machine/megadrive/fm/u_jt12/u_pg/phinc_II*}]
