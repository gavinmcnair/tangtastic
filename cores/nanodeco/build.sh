#!/bin/sh
# Builds the Data East (NanoDeco) core with Gowin and leaves out/nanodeco.bin,
# checked, and deploy/Data East/boot.core.candidate. Touches no hardware.
set -eu
cd "$(dirname "$0")"
name=nanodeco
dir=build/$name
mkdir -p build out
python3 -I tools/pack_ucode.py
python3 -I tools/make_config.py
tools/assemble.sh tools/files.txt $dir/src
# JTFRAME's macros (upstream build/defines.txt) as a header compiled first
sed 's/^\([^=]*\)=\{0,1\}\(.*\)$/`define \1 \2/' tools/defines.txt > $dir/src/nd_defs.vh
{
    echo "set here [file normalize [file dirname [info script]]]"
    echo "cd \$here"
    echo "set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C"
    echo "add_file -type verilog src/nd_defs.vh"
    while read -r f; do echo "add_file -type verilog src/$f"; done < $dir/src/list.txt
    echo "add_file -type cst ../../nanodeco.cst"
    echo "add_file -type sdc ../../nanodeco.sdc"
    echo "set_option -synthesis_tool gowinsynthesis"
    echo "set_option -output_base_name $name"
    echo "set_option -top_module nd_tn20k_top"
    echo "set_option -verilog_std sysv2017"
    echo "set_option -include_path \"\$here/src/inc;\$here/src\""
    # the SD card pins are dual purpose; the JTAG pins are left alone, so that
    # the next core can be loaded
    echo "set_option -use_sspi_as_gpio 1"
    echo "set_option -place_option ${PLACE:-2}"
    echo "set_option -route_option ${ROUTE:-1}"
    echo "set_option -rw_check_on_ram 1"
    echo "set_option -bit_compress 0"
    echo "run all"
} > $dir/build.tcl

free_kb=$(df -k . | awk 'NR==2 {print $4}')
[ "$free_kb" -gt 1572864 ] || { echo "less than 1.5 GB free, not building" >&2; exit 1; }
tools/wait_load.sh

rm -rf $dir/impl
rm -f out/$name.bin out/unchecked.bin
if ! (cd $dir && SLOT_DIR=${SLOT_DIR:-/tmp/gowin-slots-overnight} \
        sh ../../../spectrum/tools/gowin_slot.sh nice -n 15 ../../../../shared/tang/tools/gw_sh.sh \
        build.tcl -NSAppSleepDisabled YES < /dev/null > ../../out/build.log 2>&1); then
    echo "build failed, see out/build.log" >&2; grep -E '^ERROR' out/build.log | head >&2; exit 1
fi
if grep -E '^ERROR|Cannot open file|can.t open file' out/build.log; then exit 1; fi
if grep -E 'EX3638|EX2526|EX2420|DI0003' out/build.log; then
    echo "a warning this design must not have, see above" >&2; exit 1
fi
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
python3 tools/check_timing.py out/timing.html
mv out/unchecked.bin out/$name.bin
mkdir -p "deploy/Data East/disk" "deploy/Data East/licences"
cp out/$name.bin "deploy/Data East/boot.core.candidate"
cp upstream/LICENSE "deploy/Data East/licences/GPL-3.0.txt"
cp LICENCES.md "deploy/Data East/LICENCES.txt"
python3 -I tools/iocheck.py $dir/impl/pnr/${name}_tr_content.html
(cd deploy && shasum -a 256 "Data East/boot.core.candidate" > SHA256SUMS && cat SHA256SUMS)
echo "out/$name.bin: $size bytes, no timing violations, JTAG pins left alone"
