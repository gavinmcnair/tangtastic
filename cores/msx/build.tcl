# Run through build.sh. Sources: upstream/ (RetroSilicon/MSXnano standalone 38eb7cd, unchanged),
# rtl/ (patched copies made by tools/make_rtl.py, and ours), vendor/mistle/ (MiSTle SD/SPI/overlay).
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

add_file upstream/fpga/jtopl/jt2413.v
add_file upstream/fpga/jtopl/jtopl.v
add_file upstream/fpga/jtopl/jtopl2.v
add_file upstream/fpga/jtopl/jtopl_acc.v
add_file upstream/fpga/jtopl/jtopl_csr.v
add_file upstream/fpga/jtopl/jtopl_div.v
add_file upstream/fpga/jtopl/jtopl_eg.v
add_file upstream/fpga/jtopl/jtopl_eg_cnt.v
add_file upstream/fpga/jtopl/jtopl_eg_comb.v
add_file upstream/fpga/jtopl/jtopl_eg_ctrl.v
add_file upstream/fpga/jtopl/jtopl_eg_final.v
add_file upstream/fpga/jtopl/jtopl_eg_pure.v
add_file upstream/fpga/jtopl/jtopl_eg_step.v
add_file upstream/fpga/jtopl/jtopl_exprom.v
add_file upstream/fpga/jtopl/jtopl_lfo.v
add_file upstream/fpga/jtopl/jtopl_logsin.v
add_file upstream/fpga/jtopl/jtopl_mmr.v
add_file upstream/fpga/jtopl/jtopl_noise.v
add_file upstream/fpga/jtopl/jtopl_op.v
add_file upstream/fpga/jtopl/jtopl_pg.v
add_file upstream/fpga/jtopl/jtopl_pg_comb.v
add_file upstream/fpga/jtopl/jtopl_pg_inc.v
add_file upstream/fpga/jtopl/jtopl_pg_rhy.v
add_file upstream/fpga/jtopl/jtopl_pg_sum.v
add_file upstream/fpga/jtopl/jtopl_pm.v
add_file upstream/fpga/jtopl/jtopl_reg.v
add_file upstream/fpga/jtopl/jtopl_reg_ch.v
add_file upstream/fpga/jtopl/jtopl_sh.v
add_file upstream/fpga/jtopl/jtopl_sh_rst.v
add_file upstream/fpga/jtopl/jtopl_single_acc.v
add_file upstream/fpga/jtopl/jtopl_slot_cnt.v
add_file upstream/fpga/jtopl/jtopl_timers.v
add_file upstream/fpga/jtopl/jtopll_mmr.v
add_file upstream/fpga/jtopl/jtopll_reg.v
add_file upstream/fpga/jtopl/jtopll_reg_ch.v
add_file upstream/fpga/pulse_min_max/pulse_max.v
add_file upstream/fpga/pulse_min_max/pulse_min.v
add_file upstream/fpga/src/bios_msx2p.v
add_file upstream/fpga/src/gowin/clk_108p.v
add_file upstream/fpga/src/gowin_clkdiv/gowin_clkdiv.v
add_file upstream/fpga/src/impulse.v
add_file upstream/fpga/src/logo_fm.v
add_file rtl/memory.v
add_file upstream/fpga/src/ocm/rtc.v
add_file upstream/fpga/src/psg_filter.v
add_file upstream/fpga/src/subrom_msx2p.v
add_file upstream/fpga/src/wondertang/dpram.v
add_file upstream/fpga/src/wondertang/flash.v
add_file upstream/fpga/src/wondertang/pinfilter.v
add_file rtl/clockdiv.v
add_file upstream/fpga/tn_vdp_v3_v9958/src/gowin/clk_135.v
add_file upstream/fpga/tn_vdp_v3_v9958/src/hdmi/audio_clock_regeneration_packet.sv
add_file upstream/fpga/tn_vdp_v3_v9958/src/hdmi/audio_info_frame.sv
add_file upstream/fpga/tn_vdp_v3_v9958/src/hdmi/audio_sample_packet.sv
add_file upstream/fpga/tn_vdp_v3_v9958/src/hdmi/auxiliary_video_information_info_frame.sv
add_file upstream/fpga/tn_vdp_v3_v9958/src/hdmi/hdmi.sv
add_file upstream/fpga/tn_vdp_v3_v9958/src/hdmi/packet_assembler.sv
add_file upstream/fpga/tn_vdp_v3_v9958/src/hdmi/packet_picker.sv
add_file upstream/fpga/tn_vdp_v3_v9958/src/hdmi/serializer.sv
add_file upstream/fpga/tn_vdp_v3_v9958/src/hdmi/source_product_description_info_frame.sv
add_file upstream/fpga/tn_vdp_v3_v9958/src/hdmi/tmds_channel.sv
add_file upstream/fpga/tn_vdp_v3_v9958/src/memory_controller.v
add_file upstream/fpga/tn_vdp_v3_v9958/src/sdram.v
add_file upstream/fpga/tn_vdp_v3_v9958/src/vram.v
add_file upstream/fpga/G80A/T80s.vhd
add_file upstream/fpga/G80A/g80a.vhd
add_file upstream/fpga/G80A/t80.vhd
add_file upstream/fpga/G80A/t80_alu.vhd
add_file upstream/fpga/G80A/t80_mcode.vhd
add_file upstream/fpga/G80A/t80_pack.vhd
add_file upstream/fpga/G80A/t80_reg.vhd
add_file rtl/YM2149.vhdl
add_file upstream/fpga/denoise/denoise.vhd
add_file upstream/fpga/monostable/monostable.vhd
add_file upstream/fpga/src/gowin_clkdiv2/gowin_clkdiv2.vhd
add_file upstream/fpga/src/ocm/lpf.vhd
add_file upstream/fpga/src/ocm/scc_wave2.vhd
add_file upstream/fpga/src/ocm/swioports.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/ram.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_colordec.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_command.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_doublebuf.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_graphic123m.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_graphic4567.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_hvcounter.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_interrupt.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_linebuf.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_ntsc_pal.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_package.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_register.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_spinforam.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_sprite.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_ssg.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_text12.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_vga.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vdp_wait_control.vhd
add_file upstream/fpga/tn_vdp_v3_v9958/src/vdp/vencode.vhd
add_file upstream/fpga/src/usb/hid.v
add_file rtl/usb_keyboard_msx.vhd
add_file rtl/msx_top.v
add_file rtl/v9958_top.v
add_file rtl/companion_msx.v
add_file rtl/sysctrl_msx.v
add_file rtl/cart_loader.v
add_file rtl/megaram.v
add_file vendor/mistle/mcu_spi.v
add_file vendor/mistle/sd_card.v
add_file vendor/mistle/sd_rw.v
add_file vendor/mistle/sdcmd_ctrl.v
add_file vendor/mistle/osd_u8g2.v
add_file vendor/mistle/sector_dpram.v
add_file msx.cst
add_file msx.sdc

set_option -synthesis_tool gowinsynthesis
set_option -output_base_name msx
set_option -verilog_std sysv2017
set_option -top_module top
set_option -include_path upstream/fpga/src
# the SD card and flash pins are dual purpose; the JTAG pins are left alone, so that the
# Companion can load the next core
set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1
set_option -rw_check_on_ram 1
set_option -place_option 2
set_option -route_option 1
set_option -bit_compress 0
set_option -gen_verilog_sim_netlist 1

run all
