# Run through build.sh (it prepares gen/, takes a build slot and checks the
# result).
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

foreach f {
    rtl/md_tn20k_top.sv rtl/md_machine.sv rtl/md_companion.v rtl/sysctrl_md.v
    rtl/hid_md.v rtl/md_media.sv rtl/md_quirks.v rtl/md_i2c_eeprom.v rtl/md_video.sv rtl/sector_dpram.v
    gen/nanomig/mcu_spi.v gen/nanomig/sd_card.v gen/nanomig/sd_rw.v gen/nanomig/sdcmd_ctrl.v
    gen/src/frame_sync.sv
    gen/src/memory/sdram_md20k.v gen/src/nano20k/gowin_pll_sys.v gen/src/nano20k/gowin_pll_hdmi.v
    gen/src/hdmi/audio_clock_regeneration_packet.sv gen/src/hdmi/audio_info_frame.sv
    gen/src/hdmi/audio_sample_packet.sv
    gen/src/hdmi/auxiliary_video_information_info_frame.sv gen/src/hdmi/hdmi.sv
    gen/src/hdmi/packet_assembler.sv gen/src/hdmi/packet_picker.sv gen/src/hdmi/serializer.sv
    gen/src/hdmi/source_product_description_info_frame.sv gen/src/hdmi/tmds_channel.sv
    gen/src/system.sv
    gen/src/common/dpram.v gen/src/common/dpram32_block.v gen/src/common/dpram_block.v
    gen/src/common/sdpram_block.v
    gen/src/fx68k/fx68k.sv gen/src/fx68k/fx68kAlu.sv gen/src/fx68k/uaddrPla.sv
    gen/src/t80/t80.v gen/src/t80/t80_alu.v gen/src/t80/t80_mcode.v gen/src/t80/t80_reg.v
    gen/src/t80/t80s.v
    gen/src/vdp/vdp.v gen/src/vdp/vdp_common.v
    gen/src/peripherals/gen_io.sv gen/src/jt12_genmix_small.v
    gen/src/jt89/jt89.v gen/src/jt89/jt89_mixer.v gen/src/jt89/jt89_noise.v
    gen/src/jt89/jt89_tone.v gen/src/jt89/jt89_vol.v
} { add_file -type verilog $f }
# the YM2612: every file of jt12 except the resampling mixer, which this build
# does not use
foreach f [concat [glob gen/src/jt12/*.v] [glob gen/src/jt12/adpcm/*.v]] {
    add_file -type verilog $f
}
add_file -type cst md.cst
add_file -type sdc md.sdc

set_option -synthesis_tool gowinsynthesis
set_option -output_base_name md
set_option -verilog_std sysv2017
set_option -top_module md_tn20k_top
# as upstream
set_option -rw_check_on_ram 1
set_option -ireg_in_iob 1
set_option -oreg_in_iob 1
set_option -ioreg_in_iob 1
# the SD card pins are dual purpose; the JTAG pins are left as JTAG, so that the
# next core can be loaded
set_option -use_sspi_as_gpio 1
set_option -place_option 2
set_option -route_option 1
set_option -bit_compress 0

run all
