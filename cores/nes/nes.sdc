// Clocks of the NES core. The NES clock and SDRAM settings are NESTang's
// src/boards/nano20k.sdc.
create_clock -name sys_clk -period 37.04 [get_ports {sys_clk}]
create_clock -name fclk -period 15.43 [get_nets {fclk}]
create_generated_clock -name clk -source [get_nets {fclk}] -divide_by 3 [get_nets {clk}]

// HDMI: 371.25 MHz and the 74.25 MHz pixel clock divided from it
create_clock -name hclk5 -period 2.6936 [get_nets {hclk5}]
create_generated_clock -name hclk -source [get_nets {hclk5}] -divide_by 5 [get_nets {hclk}]

// the SPI clock from the Pico (20 MHz)
create_clock -name clk_spi -period 50 [get_ports {spi_sck}]
set_clock_groups -asynchronous -group [get_clocks {clk_spi}] -group [get_clocks {clk fclk}] -group [get_clocks {hclk hclk5}] -group [get_clocks {sys_clk}]

// NES to SDRAM, 3 fclk cycles
set_multicycle_path 3 -end -setup -from [get_clocks {clk}] -to [get_clocks {fclk}]
set_multicycle_path 2 -end -hold -from [get_clocks {clk}] -to [get_clocks {fclk}]

// SDRAM to NES, 2 fclk cycles
set_multicycle_path 2 -start -setup -from [get_clocks {fclk}] -to [get_clocks {clk}]
set_multicycle_path 1 -start -hold -from [get_clocks {fclk}] -to [get_clocks {clk}]
