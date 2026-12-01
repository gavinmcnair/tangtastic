# The VHDL of the machine in compile order (paths from the project folder).
VHDL_FILES="
gen/vhdl/scramble_pack.vhd
gen/vhdl/T80/T80_ALU.vhd
gen/vhdl/T80/T80_MCode.vhd
gen/vhdl/T80/T80_Reg.vhd
gen/vhdl/T80/T80.vhd
gen/vhdl/T80/T80s.vhd
gen/vhdl/dpram.vhd
gen/vhdl/dpram2.vhd
gen/vhdl/i82c55.vhd
gen/vhdl/YM2149_linmix_sep.vhd
rtl/vhdl/mult18x18.vhd
gen/vhdl/scramble_video.vhd
gen/vhdl/scramble_audio.vhd
gen/vhdl/scramble.vhd
rtl/vhdl/arcade_hw.vhd
"

# Donkey Kong: its two processors are VHDL, the rest Verilog.
DK_T80="
gen/dkong/T80/T80_Pack.vhd
gen/dkong/T80/T80_ALU.vhd
gen/dkong/T80/T80_MCode.vhd
gen/dkong/T80/T80_Reg.vhd
gen/dkong/T80/T80.vhd
gen/dkong/T80/T80pa.vhd
"
DK_T48=""
for f in t48_pack-p alu_pack-p cond_branch_pack-p decoder_pack-p dmem_ctrl_pack-p \
    pmem_ctrl_pack-p t48_comp_pack-p t48_core_comp_pack-p alu bus_mux clock_ctrl \
    cond_branch db_bus decoder dmem_ctrl int opc_decoder opc_table p1 p2 \
    pmem_ctrl psw syn_ram-e timer t48_core; do
    DK_T48="$DK_T48 gen/dkong/t48/$f.vhd"
done
DK_VERILOG="
rtl/dkong/dkong_core.sv
rtl/dkong/dpram.v
gen/dkong/dkong_adec.v
gen/dkong/dkong_bram.v
gen/dkong/dkong_col_pal.v
gen/dkong/dkong_dma.v
gen/dkong/dkong_hv_count.v
gen/dkong/dkong_logic.v
gen/dkong/dkong_obj.v
gen/dkong/dkong_sound.v
gen/dkong/dkong_soundboard.sv
gen/dkong/dkong_top.v
gen/dkong/dkong_vram.v
gen/dkong/dkong_wav_sound.sv
gen/dkong/dkongjr_dac.sv
gen/dkong/dkongjr_iir_filter.v
gen/dkong/i8035ip.v
gen/dkong/mister-discrete/Log2highacc.sv
gen/dkong/mister-discrete/natural_log.sv
gen/dkong/mister-discrete/LFSR.sv
gen/dkong/mister-discrete/resistive_two_way_mixer.sv
gen/dkong/mister-discrete/astable_555_vco.sv
gen/dkong/mister-discrete/resistor_capacitor_low_pass_filter.sv
gen/dkong/mister-discrete/resistor_capacitor_high_pass_filter.sv
gen/dkong/mister-discrete/rate_of_change_limiter.sv
gen/dkong/mister-discrete/invertor_square_wave_oscilator.sv
gen/dkong/mister-discrete/dk_walk.sv
"
