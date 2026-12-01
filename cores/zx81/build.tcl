# Run by build.sh from build/gowin:  gw_sh ../../build.tcl
set root ../..
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

# the Z80 (upstream T80, VHDL), made ready by tools/prepare.py
add_file $root/gen/t80/T80_ALU.vhd
add_file $root/gen/t80/T80_MCode.vhd
add_file $root/gen/t80/T80_Reg.vhd
add_file $root/gen/t80/T80.vhd
add_file $root/gen/t80/T80pa.vhd
add_file $root/gen/ym2149.sv

add_file $root/rtl/zx81_top.sv
add_file $root/rtl/plls.v
add_file $root/rtl/serializer.sv
add_file $root/rtl/zx_soc.v
add_file $root/rtl/zx_machine.sv
add_file $root/rtl/zx_memory.v
add_file $root/rtl/zx_keyboard.v
add_file $root/rtl/zx_autoload.v
add_file $root/rtl/zx_files.v
add_file $root/rtl/zx_framebuffer.v
add_file $root/rtl/sdram32.v
add_file $root/rtl/zx_video_out.v
add_file $root/rtl/zx_osd.v
add_file $root/rtl/sysctrl_zx81.v
add_file $root/rtl/hid_zx81.v

add_file $root/vendor/mistle/mcu_spi.v
add_file $root/vendor/mistle/sd_card.v
add_file $root/vendor/mistle/sd_rw.v
add_file $root/vendor/mistle/sdcmd_ctrl.v
add_file $root/vendor/mistle/sector_dpram.v
add_file $root/vendor/porting/companion_rom_loader.v

add_file $root/vendor/hdmi/hdmi.sv
add_file $root/vendor/hdmi/audio_clock_regeneration_packet.sv
add_file $root/vendor/hdmi/audio_info_frame.sv
add_file $root/vendor/hdmi/audio_sample_packet.sv
add_file $root/vendor/hdmi/auxiliary_video_information_info_frame.sv
add_file $root/vendor/hdmi/packet_assembler.sv
add_file $root/vendor/hdmi/packet_picker.sv
add_file $root/vendor/hdmi/source_product_description_info_frame.sv
add_file $root/vendor/hdmi/tmds_channel.sv

add_file $root/zx81.cst
add_file $root/zx81.sdc

set_option -synthesis_tool gowinsynthesis
set_option -output_base_name zx81
set_option -verilog_std sysv2017
set_option -vhdl_std vhd2008
set_option -top_module zx81_top
# the SD card pins are dual purpose; the JTAG pins are left alone
set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1
set_option -rw_check_on_ram 0
set_option -place_option 2
set_option -route_option 1
set_option -replicate_resources 1

run all
