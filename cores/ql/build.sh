#!/bin/sh
# Builds the Sinclair QL core with Gowin and leaves out/ql.bin and the deploy
# candidate, checked. Touches no hardware. One Gowin build at a time on this
# machine: it waits while another runs or the load is above 9.
#   ./build.sh            PLACE=n ROUTE=n to try other options
set -eu
cd "$(dirname "$0")"
name=ql
. tools/sources.sh
python3 -I tools/make_config.py > /dev/null
python3 -I tools/make_rom.py
python3 -I tools/check_declared.py rtl/ql_core.sv rtl/ql_tn20k_top.sv \
    rtl/ql_ipc_builtin.sv rtl/ql_rom_source.sv rtl/ql_sysctrl.sv
dir=build/gowin
mkdir -p $dir out
T48="t48_pack-p alu_pack-p cond_branch_pack-p decoder_pack-p dmem_ctrl_pack-p
 pmem_ctrl_pack-p t48_tb_pack-p t48_comp_pack-p t48_core_comp_pack-p alu bus_mux
 clock_ctrl cond_branch db_bus decoder dmem_ctrl int opc_decoder opc_table p1 p2
 pmem_ctrl psw timer t48_core generic_ram_ena t49_rom-e t49_rom-struct-a
 t8049_notri"
H="hdmi audio_clock_regeneration_packet audio_info_frame audio_sample_packet
 auxiliary_video_information_info_frame packet_assembler packet_picker serializer
 source_product_description_info_frame tmds_channel"
{
    echo "set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C"
    for f in rtl/ql_tn20k_top.sv rtl/nanoql_hdmi.sv rtl/ql_hdmi_audio.sv $CORE $SD \
            $U/gowin_rpll/pll_160m.v $U/gowin_rpll/pll_371m.v; do
        echo "add_file ../../$f"
    done
    for f in $T48; do echo "add_file ../../$U/ipc/t48/$f.vhd"; done
    echo "add_file ../../$U/ipc/rom_t49.sv"
    echo "add_file ../../$U/ipc/ql_ipc_t48.sv"
    for f in $H; do echo "add_file ../../$U/hdmi/$f.sv"; done
    for f in ql.cst ql.sdc $U/fx68k/microrom.mem $U/fx68k/nanorom.mem; do
        echo "add_file ../../$f"
    done
    echo "set_option -synthesis_tool gowinsynthesis"
    echo "set_option -output_base_name $name"
    echo "set_option -top_module ql_tn20k_top"
    echo "set_option -verilog_std sysv2017"
    # the SD card pins are dual purpose; the JTAG pins are left alone, so that
    # the next core can be loaded
    echo "set_option -use_sspi_as_gpio 1"
    echo "set_option -use_mspi_as_gpio 1"
    echo "set_option -use_jtag_as_gpio 0"
    echo "set_option -place_option ${PLACE:-2}"
    echo "set_option -route_option ${ROUTE:-1}"
    echo "set_option -bit_compress 1"
    echo "run all"
} > $dir/build.tcl

free_kb=$(df -k . | awk 'NR==2 {print $4}')
[ "$free_kb" -gt 1572864 ] || { echo "less than 1.5 GB free, not building" >&2; exit 1; }
while pgrep -x gw_sh >/dev/null ||
      [ "$(sysctl -n vm.loadavg | awk '{print ($2 > 9)}')" = 1 ]; do
    sleep 30
done

rm -f out/$name.bin out/unchecked.bin $dir/impl/pnr/$name.fs
if ! (cd $dir && SLOT_DIR=${SLOT_DIR:-/tmp/gowin-slots-overnight} \
        sh ../../../spectrum/tools/gowin_slot.sh nice -n 15 ../../../../shared/tang/tools/gw_sh.sh \
        build.tcl -NSAppSleepDisabled YES < /dev/null > ../../out/build.log 2>&1); then
    echo "build failed, see out/build.log" >&2; grep -E '^ERROR' out/build.log | head >&2; exit 1
fi
if grep -E '^ERROR|Cannot open file|can.t open file' out/build.log; then exit 1; fi
if grep EX3638 out/build.log; then exit 1; fi
[ -f $dir/impl/pnr/$name.fs ] || { echo "no bitstream, see out/build.log" >&2; exit 1; }
python3 -I ../../shared/tang/tools/fs_to_bin.py $dir/impl/pnr/$name.fs out/unchecked.bin
cp $dir/impl/pnr/$name.rpt.txt out/resources.rpt.txt
cp $dir/impl/pnr/${name}_tr_content.html out/timing.html
cp $dir/impl/pnr/$name.pin.html out/pins.html
cp $dir/impl/pnr/device.cfg out/device.cfg
grep -q '^set JTAG regular_io = false' out/device.cfg ||
    { echo "the JTAG pins are not left as JTAG: see out/device.cfg" >&2; exit 1; }
size=$(wc -c < out/unchecked.bin | tr -d ' ')
[ "$size" -le 913408 ] || { echo "bitstream of $size bytes is too large" >&2; exit 1; }
python3 -I tools/check_timing.py out/timing.html
mv out/unchecked.bin out/$name.bin
d="deploy/Sinclair QL"
rm -rf deploy
mkdir -p "$d/disk" "$d/licences"
cp out/$name.bin "$d/boot.core.candidate"
# the ROM is not in the core: each file the system can start carries it
cp gen/minerva.rom "$d/disk/!QL BASIC.rom"
python3 -I tools/mkmdv.py gen/demo.mdv DEMOS software/boot software/snake_bas \
    software/colours_bas software/keys_bas
python3 -I tools/mkmdv.py gen/blank.mdv BLANK
cat gen/minerva.rom gen/demo.mdv > "$d/disk/Demos.ql"
cat gen/minerva.rom gen/blank.mdv > "$d/disk/Blank cartridge.ql"
cp tools/deploy_minerva.txt "$d/licences/Minerva.txt"
git -C upstream/Minerva archive --format=tar --prefix=Minerva-29e5365/ HEAD |
    gzip -n > "$d/licences/Minerva-source-29e5365.tar.gz"
cp tools/deploy_licences.txt "$d/LICENCES.txt"
cp upstream/NanoQL/LICENSE "$d/licences/GPL-3.0.txt"
cp upstream/Minerva/LICENSE "$d/licences/GPL-2.0.txt"
sed -n '1,/Please report bugs/p' $U/ipc/t48/t48_core.vhd > "$d/licences/T48.txt"
(cd deploy && find . -type f ! -name SHA256SUMS -print0 | sort -z |
    xargs -0 shasum -a 256 > SHA256SUMS)
shasum -a 256 "$d/boot.core.candidate"
echo "out/$name.bin: $size bytes, no timing violations, JTAG pins left alone"
