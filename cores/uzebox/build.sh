#!/bin/sh
# Builds the Uzebox core with Gowin and leaves out/uzebox.bin, checked.
# Touches no hardware.
set -eu
cd "$(dirname "$0")"
name=uzebox
tools/apply.sh
python3 tools/make_config.py > /dev/null
python3 tools/rom_bits.py
python3 tools/check_declared.py rtl/*.v
dir=build/$name
mkdir -p $dir out
u=gen/uzetang/rtl
sources="rtl/uze_tn20k_top.v rtl/uze_machine.v rtl/uze_media.v rtl/uze_sdcard.v
    rtl/uze_osd.v rtl/companion_uze.v rtl/sysctrl_uze.v rtl/hid_uze.v
    $u/uzebox_system.v $u/uzebox_core.v $u/avr_soc.v $u/avr_cpu.v $u/avr_io.v
    $u/flash_bank.v $u/snes_pad.v $u/spiram_emu.v $u/sdram_ctl.v
    $u/video_capture.v $u/framelock.v $u/uzebox_hdmi.v
    vendor/mistle/mcu_spi.v vendor/mistle/sd_card.v vendor/mistle/sd_rw.v
    vendor/mistle/sdcmd_ctrl.v vendor/mistle/sector_dpram.v
    $u/hdmi/hdmi.sv $u/hdmi/tmds_channel.sv $u/hdmi/packet_picker.sv
    $u/hdmi/packet_assembler.sv $u/hdmi/audio_clock_regeneration_packet.sv
    $u/hdmi/audio_info_frame.sv $u/hdmi/audio_sample_packet.sv
    $u/hdmi/auxiliary_video_information_info_frame.sv
    $u/hdmi/source_product_description_info_frame.sv $u/hdmi/serializer.sv"
{
    echo "set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C"
    for f in $sources uzebox.cst uzebox.sdc; do echo "add_file ../../$f"; done
    echo "set_option -synthesis_tool gowinsynthesis"
    echo "set_option -output_base_name $name"
    echo "set_option -top_module uze_tn20k_top"
    echo "set_option -verilog_std sysv2017"
    echo "set_option -include_path {../../$u}"
    # the SD card pins are dual purpose; the JTAG pins are left alone, so that
    # the next core can be loaded
    echo "set_option -use_sspi_as_gpio 1"
    echo "set_option -use_mspi_as_gpio 1"
    echo "set_option -place_option ${PLACE:-2}"
    echo "set_option -route_option ${ROUTE:-1}"
    echo "set_option -rw_check_on_ram 1"
    echo "set_option -bit_compress 0"
    echo "run all"
} > $dir/build.tcl

free_kb=$(df -k . | awk 'NR==2 {print $4}')
[ "$free_kb" -gt 1572864 ] || { echo "less than 1.5 GB free, not building" >&2; exit 1; }

rm -f out/$name.bin out/unchecked.bin $dir/impl/pnr/$name.fs
if ! (cd $dir && SLOT_DIR=${SLOT_DIR:-/tmp/gowin-slots-overnight} \
        sh ../../../spectrum/tools/gowin_slot.sh nice -n 15 ../../../../shared/tang/tools/gw_sh.sh \
        build.tcl -NSAppSleepDisabled YES < /dev/null > ../../out/build.log 2>&1); then
    echo "build failed, see out/build.log" >&2; grep -E '^ERROR' out/build.log | head >&2; exit 1
fi
if grep -E '^ERROR|Cannot open file|can.t open file' out/build.log; then exit 1; fi
if grep EX3638 out/build.log; then exit 1; fi
[ -f $dir/impl/pnr/$name.fs ] || { echo "no bitstream, see out/build.log" >&2; exit 1; }
python3 ../../shared/tang/tools/fs_to_bin.py $dir/impl/pnr/$name.fs out/unchecked.bin
cmp -s out/unchecked.bin $dir/impl/pnr/$name.bin || echo "note: differs from Gowin's own .bin"
cp $dir/impl/pnr/$name.rpt.txt out/resources.rpt.txt
cp $dir/impl/pnr/${name}_tr_content.html out/timing.html
cp $dir/impl/pnr/$name.pin.html out/pins.html
cp $dir/impl/pnr/device.cfg out/device.cfg
grep -q '^set JTAG regular_io = false' out/device.cfg ||
    { echo "the JTAG pins are not left as JTAG: see out/device.cfg" >&2; exit 1; }
size=$(wc -c < out/unchecked.bin | tr -d ' ')
[ "$size" -le 913408 ] || { echo "bitstream of $size bytes is too large" >&2; exit 1; }
python3 tools/check_config_rom.py out/unchecked.bin gen/config.hex \
    gen/bootloader.hex gen/eeprom_blank.hex
python3 tools/check_timing.py out/timing.html
mv out/unchecked.bin out/$name.bin
mkdir -p deploy/Uzebox
cp out/$name.bin deploy/Uzebox/boot.core.candidate
shasum -a 256 deploy/Uzebox/boot.core.candidate
echo "out/$name.bin: $size bytes, no timing violations, JTAG pins left alone"
