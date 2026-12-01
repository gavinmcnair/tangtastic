#!/bin/sh
# Builds the Vectrex core with Gowin and leaves out/vectrex.bin, checked.
# Touches no hardware. The Gowin slot (two shared by all agents) is taken with
#   SLOT_DIR=/tmp/gowin-slots-overnight
set -eu
cd "$(dirname "$0")"
name=vectrex
python3 tools/make_config.py > /dev/null
python3 tools/check_declared.py rtl/*.sv rtl/*.v
dir=build/$name
out=out/$name
mkdir -p $dir $out
sources="rtl/vec_tn20k_top.sv rtl/vec_machine.sv rtl/vec_system.sv rtl/vec_via.v
    rtl/vec_beam.sv rtl/vfb_mem.sv rtl/vfb_video.sv rtl/vec_flash_loader.v
    rtl/companion_vectrex.v rtl/sysctrl_vectrex.v rtl/hid_vectrex.v
    vendor/mc6809/mc6809i_ce.v
    vendor/jt49/jt49.v vendor/jt49/jt49_bus.v vendor/jt49/jt49_cen.v
    vendor/jt49/jt49_div.v vendor/jt49/jt49_eg.v vendor/jt49/jt49_exp.v
    vendor/jt49/jt49_noise.v
    vendor/porting/companion_rom_loader.v
    vendor/mistle/mcu_spi.v vendor/mistle/osd_u8g2.v vendor/mistle/sd_card.v
    vendor/mistle/sd_rw.v vendor/mistle/sdcmd_ctrl.v vendor/mistle/sector_dpram.v
    vendor/hdmi/audio_clock_regeneration_packet.sv vendor/hdmi/audio_info_frame.sv
    vendor/hdmi/audio_sample_packet.sv
    vendor/hdmi/auxiliary_video_information_info_frame.sv vendor/hdmi/hdmi.sv
    vendor/hdmi/packet_assembler.sv vendor/hdmi/packet_picker.sv
    vendor/hdmi/serializer.sv vendor/hdmi/source_product_description_info_frame.sv
    vendor/hdmi/tmds_channel.sv"
{
    echo "set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C"
    for f in $sources vectrex.cst vectrex.sdc; do echo "add_file ../../$f"; done
    echo "set_option -synthesis_tool gowinsynthesis"
    echo "set_option -output_base_name $name"
    echo "set_option -verilog_std sysv2017"
    echo "set_option -top_module vec_tn20k_top"
    # SD card and flash pins are dual purpose; the JTAG pins are left alone, so
    # that the next core can be loaded
    echo "set_option -use_sspi_as_gpio 1"
    echo "set_option -use_mspi_as_gpio 1"
    echo "set_option -place_option 2"
    echo "set_option -route_option 1"
    echo "set_option -rw_check_on_ram 1"
    echo "set_option -bit_compress 0"
    echo "run all"
} > $dir/build.tcl

free_kb=$(df -k . | awk 'NR==2 {print $4}')
[ "$free_kb" -gt 1572864 ] || { echo "less than 1.5 GB free, not building" >&2; exit 1; }

rm -f out/$name.bin $out/unchecked.bin $dir/impl/pnr/$name.fs
if ! (cd $dir && SLOT_DIR=${SLOT_DIR:-/tmp/gowin-slots-overnight} \
        sh ../../../spectrum/tools/gowin_slot.sh nice -n 15 ../../../../shared/tang/tools/gw_sh.sh \
        build.tcl -NSAppSleepDisabled YES < /dev/null > ../../$out/build.log 2>&1); then
    echo "build failed, see $out/build.log" >&2; grep -E '^ERROR' $out/build.log | head >&2; exit 1
fi
if grep -E '^ERROR|Cannot open file|can.t open file' $out/build.log; then exit 1; fi
if grep EX3638 $out/build.log; then exit 1; fi
[ -f $dir/impl/pnr/$name.fs ] || { echo "no bitstream, see $out/build.log" >&2; exit 1; }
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
python3 tools/check_config_rom.py $out/unchecked.bin gen/config.hex
python3 tools/check_timing.py $out/timing.html
python3 tools/iocheck.py $out/timing.html
mv $out/unchecked.bin out/$name.bin
echo "out/$name.bin: $size bytes, no timing violations, JTAG pins left alone"
