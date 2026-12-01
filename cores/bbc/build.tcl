# Build with ./build.sh (from bbc/). Upstream files come from upstream/, fetched
# by ./setup.sh at the pinned commit and used unchanged.
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

set up upstream
# the 6502 and the upstream core, in the order of upstream's project file
foreach f {
    AtomBusMon/src/T6502/T65_ALU.vhd
    AtomBusMon/src/T6502/T65_MCode.vhd
    AtomBusMon/src/T6502/T65_Pack.vhd
    AtomBusMon/src/T6502/T65.vhd
    src/common/audioresampler/buffer_ram.vhd
    src/common/audioresampler/coeff_rom.vhd
    src/common/audioresampler/sample_rate_converter.vhd
    src/common/audioresampler/sample_rate_converter_pkg.vhd
    src/common/bbc_micro_core.vhd
    src/common/CoPro6502.vhd
    src/common/hdmi/encoder.vhd
    src/common/hdmi/hdmidataencoder.v
    src/common/hdmi/hdmidelay.vhd
    src/common/hdmi/hdmi.vhd
    src/common/keyboard.vhd
    src/common/m6522.vhd
    src/common/mc6845.vhd
    src/common/mouse/ps2interface.vhd
    src/common/mouse/quadrature_controller.vhd
    src/common/mouse/quadrature_fsm.vhd
    src/common/music5000/LogLinRom.vhd
    src/common/music5000/Music5000.vhd
    src/common/music5000/iir_filter.vhd
    src/common/music5000/spdif_serializer.vhd
    src/common/rtc.vhd
    src/common/saa5050.vhd
    src/common/saa5050_rom.vhd
    src/common/saa5050_rom_uninitialized.vhd
    src/common/scandoubler/linedelay.vhd
    src/common/scandoubler/rgb2vga_dpram.vhd
    src/common/scandoubler/rgb2vga_scandoubler.vhd
    src/common/SID/sid_6581.vhd
    src/common/SID/sid_coeffs.vhd
    src/common/SID/sid_components.vhd
    src/common/SID/sid_filters.vhd
    src/common/SID/sid_voice.vhd
    src/common/sn76489.vhd
    src/common/spi.vhd
    src/common/Tube/hp_bytequad.v
    src/common/Tube/hp_byte.v
    src/common/Tube/hp_flag_m.v
    src/common/Tube/hp_reg3.v
    src/common/Tube/ph_bytequad.v
    src/common/Tube/ph_byte.v
    src/common/Tube/ph_flag_m.v
    src/common/Tube/ph_reg3.v
    src/common/tuberom_65c102.vhd
    src/common/Tube/tube_comp_pack.vhd
    src/common/Tube/tube.v
    src/common/upd7002.vhd
    src/common/vidproc_orig.vhd
    src/common/vidproc.vhd
    src/common/serialula.vhd
    src/common/acia6850.vhd
    src/common/library/common.vhd
    src/gowin/src/music5000_ram_dual_port.vhd
    src/gowin/src/R65Cx2.vhd
    src/gowin/tang20k/src/sdramctl.vhd
} {
    # files patches/ changes are taken from gen/
    if {[lsearch {sn76489.vhd bbc_micro_core.vhd} [file tail $f]] >= 0} {
        add_file gen/[file tail $f]
    } else {
        add_file $up/$f
    }
}

# upstream's speech chip with patches/ applied (build.sh makes it in gen/)
add_file gen/TMS5220.vhd

# this project
add_file rtl/bbc_tang_top.vhd
add_file rtl/bbc_mem.vhd
add_file rtl/bbc_io.v
add_file rtl/bbc_sysctrl.v
add_file rtl/bbc_hid.v
add_file rtl/bbc_keyboard.v
add_file rtl/bbc_joystick.v
add_file rtl/bbc_mmc.v
add_file rtl/bbc_rom_loader.v
add_file rtl/bbc_rom_files.v
add_file rtl/bbc_control.v
add_file rtl/bbc_video.v
add_file rtl/bbc_sound_out.v
add_file rtl/bbc_sound.v
# the project's refs/ submodules, unchanged
add_file ../atarist/upstream/src/misc/mcu_spi.v
add_file ../amiga500/upstream/src/misc/sd_card.v
add_file ../amiga500/upstream/src/misc/sd_rw.v
add_file ../amiga500/upstream/src/misc/sdcmd_ctrl.v
add_file ../atarist/upstream/src/tang/nano20k/gowin_dpb/sector_dpram.v
add_file bbc.cst
add_file bbc.sdc

set_option -synthesis_tool gowinsynthesis
set_option -output_base_name bbc
set_option -top_module bbc_tang_top
set_option -vhdl_std vhd2008
set_option -verilog_std sysv2017
# the SD card and flash pins are dual purpose; the JTAG pins are left alone so
# that the next core can be loaded
set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1
set_option -loading_rate 25.000
set_option -bit_compress 1
set_option -rw_check_on_ram 0

run all
