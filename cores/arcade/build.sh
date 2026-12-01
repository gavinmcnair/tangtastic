#!/bin/sh
# Builds a core with Gowin and leaves it in out/<name>.bin, checked. Touches no
# hardware.
#   ./build.sh [arcade|dkong]          arcade (Galaxian, Frogger) by default
set -eu
cd "$(dirname "$0")"
name=${1:-arcade}
case $name in arcade|dkong) ;; *) echo "usage: $0 [arcade|dkong]" >&2; exit 2 ;; esac
. tools/files.sh
tools/prepare.sh
dir=build/$name
out=out/$name
mkdir -p $dir $out

platform="rtl/arcade_machine.sv rtl/fb_sdram.sv rtl/fb_video.sv
    rtl/companion_arcade.v rtl/sysctrl_arcade.v rtl/hid_arcade.v
    vendor/porting/companion_rom_loader.v
    vendor/mistle/mcu_spi.v vendor/mistle/osd_u8g2.v vendor/mistle/sd_card.v
    vendor/mistle/sd_rw.v vendor/mistle/sdcmd_ctrl.v vendor/mistle/sector_dpram.v
    vendor/hdmi/audio_clock_regeneration_packet.sv vendor/hdmi/audio_info_frame.sv
    vendor/hdmi/audio_sample_packet.sv
    vendor/hdmi/auxiliary_video_information_info_frame.sv vendor/hdmi/hdmi.sv
    vendor/hdmi/packet_assembler.sv vendor/hdmi/packet_picker.sv
    vendor/hdmi/serializer.sv vendor/hdmi/source_product_description_info_frame.sv
    vendor/hdmi/tmds_channel.sv"
if [ $name = arcade ]; then
    top=rtl/arcade_tn20k_top.sv
    sources="$top rtl/arcade_core.sv rtl/galaxian_sound.v $platform $VHDL_FILES"
    config=gen/config.hex
    roms="gen/config.hex gen/fir.hex gen/hit.hex"
else
    # the same top with the other core's menu; $readmemh paths are relative to
    # rtl/, where the module that reads it is
    top=gen/dkong/arcade_tn20k_top.sv
    sed 's#"\.\./gen/config\.hex"#"../gen/dkong/config.hex"#' \
        rtl/arcade_tn20k_top.sv > $top
    grep -q '"\.\./gen/dkong/config\.hex"' $top
    sources="$top $platform $DK_VERILOG $DK_T80 $DK_T48"
    config=gen/dkong/config.hex
    roms="gen/dkong/config.hex"
fi
{
    echo "set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C"
    for f in $sources arcade.cst arcade.sdc; do echo "add_file ../../$f"; done
    echo "set_option -synthesis_tool gowinsynthesis"
    echo "set_option -output_base_name $name"
    echo "set_option -verilog_std sysv2017"
    echo "set_option -vhdl_std vhd2008"
    echo "set_option -top_module arcade_tn20k_top"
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
# (the extra words stop macOS putting the windowless tool to sleep, App Nap;
# the script ignores them)
if ! (cd $dir && nice -n 15 ../../tools/gowin_slot.sh ../../../../shared/tang/tools/gw_sh.sh \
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
