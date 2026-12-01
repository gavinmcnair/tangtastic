# Build with:  cd loader && ./build.sh
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

add_file rtl/top.v
add_file rtl/pll_hdmi.v
add_file rtl/soc.v
add_file rtl/cpu_system.v
add_file rtl/flash.v
add_file rtl/ram_lane.v
add_file rtl/video.v
add_file rtl/video_timing.v
add_file rtl/text_video.v
add_file rtl/scroller.v
add_file rtl/visuals.v
add_file rtl/vis_common.v
add_file rtl/vis_wave.v
add_file rtl/vis_plasma.v
add_file rtl/vis_scope.v
add_file rtl/vis_kaleido.v
add_file rtl/vis_ridges.v
add_file rtl/vis_twister.v
add_file rtl/vis_balls.v
add_file rtl/core_mul.v
add_file rtl/spectrum.v
add_file rtl/sd_client.v
add_file rtl/av_out.sv
add_file rtl/music_player.v
add_file rtl/qoa_decoder.v
add_file rtl/sdram_slow.v
add_file rtl/sdram_test.v
add_file hdmi/audio_clock_regeneration_packet.sv
add_file hdmi/audio_info_frame.sv
add_file hdmi/audio_sample_packet.sv
add_file hdmi/auxiliary_video_information_info_frame.sv
add_file hdmi/source_product_description_info_frame.sv
add_file hdmi/packet_assembler.sv
add_file hdmi/packet_picker.sv
add_file hdmi/tmds_channel.sv
add_file hdmi/hdmi.sv
add_file rtl/companion.v
add_file rtl/sysctrl_loader.v
add_file rtl/hid_loader.v
# the processor and MiSTle's modules, used unchanged from the pinned submodules
add_file ../../deps/picorv32/picorv32.v
add_file ../atarist/upstream/src/misc/osd_u8g2.v
add_file rtl/mcu_spi_audio.v
# the card driver from NanoMig: MiSTeryNano's older one gives up on a write
# after 80 ms and then never answers again, which stalled game downloads
add_file rtl/sd_card_audio.v
add_file rtl/sd_rw.v
add_file ../amiga500/upstream/src/misc/sdcmd_ctrl.v
add_file ../atarist/upstream/src/tang/nano20k/gowin_dpb/sector_dpram.v
add_file loader.cst
add_file loader.sdc

set_option -synthesis_tool gowinsynthesis
set_option -output_base_name loader
set_option -verilog_std sysv2017
set_option -top_module top
# the SD card and flash pins are dual purpose; the JTAG pins are left alone
set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1
set_option -loading_rate 25.000
# wanted for a quicker boot from flash; Gowin leaves it off unless the design
# has unused byte values to use as keys (build.sh reports which happened)
set_option -bit_compress 1
set_option -rw_check_on_ram 0

# with the visualisations the chip is nearly full: placed and routed for timing
# (1 Dec: 84.3 MHz where 74.25 is needed; without these two, 74.4)
set_option -place_option 1
set_option -route_option 1

run all
