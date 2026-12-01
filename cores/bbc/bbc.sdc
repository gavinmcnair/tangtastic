// The 27 MHz crystal and the clocks the two PLLs make from it
create_clock -name clk_osc -period 37.037 -waveform {0 18.518} [get_ports {clk}]
create_generated_clock -name clock_96 -source [get_ports {clk}] -master_clock clk_osc -divide_by 9 -multiply_by 32 [get_nets {clock_96}]
create_generated_clock -name clock_48 -source [get_ports {clk}] -master_clock clk_osc -divide_by 9 -multiply_by 16 [get_nets {clock_48}]
create_generated_clock -name clock_135 -source [get_ports {clk}] -master_clock clk_osc -multiply_by 5 [get_nets {clock_135}]
create_generated_clock -name clock_27 -source [get_ports {clk}] -master_clock clk_osc -multiply_by 1 [get_nets {clock_27}]
// the SPI clock from the Pico (20 MHz)
create_clock -name clk_spi -period 50 -waveform {0 25} [get_ports {spi_sck}]

// machine and picture cross only through synchronisers and dual clock RAM
set_clock_groups -asynchronous -group [get_clocks {clock_48 clock_96}] -group [get_clocks {clock_27 clock_135}] -group [get_clocks {clk_spi}] -group [get_clocks {clk_osc}]

// The following are upstream's (board_timings.sdc): the 6502 and what it
// talks to are only clocked every other cycle or less.
set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/Gen*Core.core/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/Gen*Core.core/*}]  -hold -end 1

set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/crtc/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/crtc/*}]  -hold -end 1

set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/vidproc*/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/vidproc*/*}]  -hold -end 1

set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/user_via/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/user_via/*}]  -hold -end 1

set_multicycle_path -from [get_regs {bbc_micro/user_via/*}] -to [get_regs {bbc_micro/Gen*Core.core/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/user_via/*}] -to [get_regs {bbc_micro/Gen*Core.core/*}]  -hold -end 1

set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/system_via/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/system_via/*}]  -hold -end 1

set_multicycle_path -from [get_regs {bbc_micro/system_via/*}] -to [get_regs {bbc_micro/Gen*Core.core/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/system_via/*}] -to [get_regs {bbc_micro/Gen*Core.core/*}]  -hold -end 1

set_multicycle_path -from [get_regs {bbc_micro/GenCoPro6502.copro1/inst_r65c02/*}] -to [get_regs {bbc_micro/GenCoPro6502.copro1/inst_r65c02/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/GenCoPro6502.copro1/inst_r65c02/*}] -to [get_regs {bbc_micro/GenCoPro6502.copro1/inst_r65c02/*}]  -hold -end 1

set_multicycle_path -from [get_regs {bbc_micro/GenCoPro6502.copro1/inst_tube/*}] -to [get_regs {bbc_micro/Gen*Core.core/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/GenCoPro6502.copro1/inst_tube/*}] -to [get_regs {bbc_micro/Gen*Core.core/*}]  -hold -end 1

set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/GenCoPro6502.copro1/inst_tube/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/Gen*Core.core/*}] -to [get_regs {bbc_micro/GenCoPro6502.copro1/inst_tube/*}]  -hold -end 1

set_multicycle_path -from [get_regs {bbc_micro/GenCoPro6502.copro1/inst_tube/*}] -to [get_regs {bbc_micro/GenCoPro6502.copro1/inst_r65c02/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/GenCoPro6502.copro1/inst_tube/*}] -to [get_regs {bbc_micro/GenCoPro6502.copro1/inst_r65c02/*}]  -hold -end 1

set_multicycle_path -from [get_regs {bbc_micro/GenCoPro6502.copro1/inst_r65c02/*}] -to [get_regs {bbc_micro/GenCoPro6502.copro1/inst_tube/*}]  -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/GenCoPro6502.copro1/inst_r65c02/*}] -to [get_regs {bbc_micro/GenCoPro6502.copro1/inst_tube/*}]  -hold -end 1

set_operating_conditions -grade c -model slow -speed 8 -setup -hold

// The TMS5220 speech chip (upstream) runs on clock_48, but every one of its registers, the input
// registers of its multipliers included, is held unless speech_clken is high, and speech_clken is
// high for one clock at a time, at least 76 clocks apart. The paths from its registers to the
// multiplier A inputs were the 25 worst at 48 MHz. Only those are relaxed: destinations in the
// ordinary flip-flops keep one clock. Proven on the built netlist for all 764 flip-flops and 20
// multiplier input registers (each is held while speech_clken is low); see README.md.
set_multicycle_path -from [get_regs {bbc_micro/GenSpeech.Inst_Speech/*}] -to [get_pins {bbc_micro/GenSpeech.Inst_Speech/mult*/A*}] -setup -end 2
set_multicycle_path -from [get_regs {bbc_micro/GenSpeech.Inst_Speech/*}] -to [get_pins {bbc_micro/GenSpeech.Inst_Speech/mult*/A*}] -hold -end 1
