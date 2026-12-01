#!/bin/sh
# Builds the Pac-Man core with Gowin and leaves it in out/pacman.bin, checked.
# Touches no hardware. The ROMs are not in the bitstream (the game file brings
# them), so only the configuration ROM is checked in it.
#   ./build.sh
# The Mac's Gowin slots are shared: set SLOT_DIR and use the slot script of
# spectrum/ (as the overnight brief says), e.g.
#   SLOT_DIR=/tmp/gowin-slots-overnight \
#     sh ../spectrum/tools/gowin_slot.sh nice -n 15 ./build.sh
set -eu
cd "$(dirname "$0")"
name=pacman
tools/prepare.sh
dir=build/$name
out=out/$name
mkdir -p $dir $out

sources="rtl/pacman_tn20k_top.sv rtl/pacman_machine.sv rtl/pacman_core.sv
    rtl/pm_rom.v rtl/pm_vram.v gen/video.v
    rtl/fb_sdram.sv rtl/fb_video.sv
    rtl/companion_pacman.v rtl/sysctrl_pacman.v rtl/hid_pacman.v
    vendor/porting/companion_rom_loader.v
    vendor/mistle/mcu_spi.v vendor/mistle/osd_u8g2.v vendor/mistle/sd_card.v
    vendor/mistle/sd_rw.v vendor/mistle/sdcmd_ctrl.v vendor/mistle/sector_dpram.v
    vendor/hdmi/audio_clock_regeneration_packet.sv vendor/hdmi/audio_info_frame.sv
    vendor/hdmi/audio_sample_packet.sv
    vendor/hdmi/auxiliary_video_information_info_frame.sv vendor/hdmi/hdmi.sv
    vendor/hdmi/packet_assembler.sv vendor/hdmi/packet_picker.sv
    vendor/hdmi/serializer.sv vendor/hdmi/source_product_description_info_frame.sv
    vendor/hdmi/tmds_channel.sv
    vendor/T80/T80_Pack.vhd vendor/T80/T80_ALU.vhd vendor/T80/T80_MCode.vhd
    vendor/T80/T80_Reg.vhd vendor/T80/T80.vhd vendor/T80/T80pa.vhd"
roms="gen/config.hex"
{
    echo "set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C"
    for f in $sources pacman.cst pacman.sdc; do echo "add_file ../../$f"; done
    echo "set_option -synthesis_tool gowinsynthesis"
    echo "set_option -output_base_name $name"
    echo "set_option -verilog_std sysv2017"
    echo "set_option -vhdl_std vhd2008"
    echo "set_option -top_module pacman_tn20k_top"
    # the SD card pins are dual purpose; the JTAG pins are left alone, so that
    # the next core can be loaded
    echo "set_option -use_sspi_as_gpio 1"
    echo "set_option -place_option 2"
    echo "set_option -route_option 1"
    echo "set_option -rw_check_on_ram 1"
    echo "set_option -bit_compress 0"
    echo "run all"
} > $dir/build.tcl

free_kb=$(df -k . | awk 'NR==2 {print $4}')
[ "$free_kb" -gt 1572864 ] || { echo "less than 1.5 GB free, not building" >&2; exit 1; }

rm -f out/$name.bin $out/unchecked.bin $dir/impl/pnr/$name.fs
if ! (cd $dir && nice -n 15 ../../../../shared/tang/tools/gw_sh.sh \
        build.tcl -NSAppSleepDisabled YES < /dev/null > ../../$out/build.log 2>&1); then
    echo "build failed, see $out/build.log" >&2; grep -E '^ERROR' $out/build.log | head >&2; exit 1
fi
if grep -E '^ERROR|Cannot open file|can.t open file' $out/build.log; then exit 1; fi
# a signal used before its declaration may be silently disconnected
if grep EX3638 $out/build.log; then exit 1; fi
[ -f $dir/impl/pnr/$name.fs ] || { echo "no bitstream, see $out/build.log" >&2; exit 1; }

# out/<name>.bin appears only if every check passes
python3 ../../shared/tang/tools/fs_to_bin.py $dir/impl/pnr/$name.fs $out/unchecked.bin
cmp -s $out/unchecked.bin $dir/impl/pnr/$name.bin || echo "note: differs from Gowin's own .bin"
cp $dir/impl/pnr/$name.rpt.txt $out/resources.rpt.txt
cp $dir/impl/pnr/${name}_tr_content.html $out/timing.html
cp $dir/impl/pnr/$name.pin.html $out/pins.html
cp $dir/impl/pnr/device.cfg $out/device.cfg
grep -q '^set JTAG regular_io = false' $out/device.cfg ||
    { echo "the JTAG pins are not left as JTAG: see $out/device.cfg" >&2; exit 1; }
size=$(wc -c < $out/unchecked.bin | tr -d ' ')
[ "$size" -le 913408 ] || { echo "bitstream of $size bytes is too large" >&2; exit 1; }
python3 tools/check_config_rom.py $out/unchecked.bin $roms
python3 tools/check_timing.py $out/timing.html
mv $out/unchecked.bin out/$name.bin
echo "out/$name.bin: $size bytes, no timing violations, JTAG pins left alone"
