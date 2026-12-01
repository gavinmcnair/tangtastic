# Run through build.sh (it fetches sources, takes a build slot and checks the
# result).
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

foreach f {
    rtl/sms_tn20k_top.sv rtl/sms_machine.sv rtl/companion_sms.v rtl/sysctrl_sms.v
    rtl/hid_sms.v rtl/cart_ctrl.sv rtl/sms_memory.sv rtl/sms_ce.sv rtl/sms_core.sv
    rtl/sms_video.sv rtl/sector_dpram.v
    upstream/shared/sms_nano_sdram.sv upstream/shared/sms_nano_raster.v
    upstream/shared/cdc_mailbox.sv upstream/shared/reset_release.sv
    upstream/hdmi2/audio_clock_regeneration_packet.sv upstream/hdmi2/audio_info_frame.sv
    upstream/hdmi2/audio_sample_packet.sv
    upstream/hdmi2/auxiliary_video_information_info_frame.sv upstream/hdmi2/hdmi.sv
    upstream/hdmi2/packet_assembler.sv upstream/hdmi2/packet_picker.sv
    upstream/hdmi2/serializer.sv upstream/hdmi2/source_product_description_info_frame.sv
    upstream/hdmi2/tmds_channel.sv
    upstream/mistle/mcu_spi.v upstream/mistle/osd_u8g2.v upstream/mistle/sd_card.v
    upstream/mistle/sd_rw.v upstream/mistle/sdcmd_ctrl.v
    upstream/engine/system.v upstream/engine/vdp.v upstream/engine/vdp_main.v
    upstream/engine/vdp_background.v upstream/engine/vdp_sprites.v
    upstream/engine/vdp_sprite_shifter.v upstream/engine/vdp_cram.v
    upstream/engine/io.v upstream/engine/audiomix.v upstream/engine/dpram.v
    upstream/engine/spram.v upstream/engine/opll.v
    upstream/engine/t80/t80.v upstream/engine/t80/t80_alu.v upstream/engine/t80/t80_mcode.v
    upstream/engine/t80/t80_reg.v upstream/engine/t80/t80s.v
    upstream/engine/jt89/jt89.v upstream/engine/jt89/jt89_mixer.v
    upstream/engine/jt89/jt89_noise.v upstream/engine/jt89/jt89_tone.v
    upstream/engine/jt89/jt89_vol.v
} { add_file $f }
add_file sms.cst
add_file sms.sdc

set_option -synthesis_tool gowinsynthesis
set_option -output_base_name sms
set_option -verilog_std sysv2017
set_option -top_module sms_tn20k_top
# the SD card pins are dual purpose; the JTAG pins are left alone, so that the
# Companion can load the next core
set_option -use_sspi_as_gpio 1
set_option -place_option 2
# route option 2 since 2026-11-28: the system clock reaches 68.8 MHz against
# 64.8 needed (65.0 with option 1; the worst paths are inside the FM netlist).
# Pins the report does not cover were compared with tools/io_delays.py.
set_option -route_option 2
set_option -rw_check_on_ram 1
set_option -bit_compress 0

run all
