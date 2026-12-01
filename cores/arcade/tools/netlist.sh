#!/bin/sh
# There is no VHDL simulator here: Gowin turns the very VHDL that is built
# (gen/vhdl, rtl/vhdl) into its Verilog simulation netlist of the entity
# ARCADE_HW, and tools/netlist_fast.py rewrites the logic of that netlist as
# plain Verilog for Verilator (block RAM and DSP stay Gowin primitives, whose
# models are copied out of the installed prim_sim.v into gen/netlist/prims.v).
#
# Gowin may end with "Failed to place ... IOBUF(s)" (the entity has more pins
# than the package); the netlist is written all the same.
set -eu
cd "$(dirname "$0")/.."
. tools/files.sh
tools/prepare.sh
OUT=gen/netlist
stamp() { cat $VHDL_FILES tools/netlist_fast.py tools/netlist.sh | shasum -a 256; }
if [ -f $OUT/arcade_hw_fast.v ] && [ -f $OUT/stamp ] && [ "$(stamp)" = "$(cat $OUT/stamp)" ]; then
    exit 0
fi
echo "making the simulation netlist with Gowin"
mkdir -p build/netlist $OUT
{
    echo "set_device GW2A-LV18PG256C8/I7 -name GW2A-18C"
    for f in $VHDL_FILES; do echo "add_file ../../$f"; done
    echo "set_option -synthesis_tool gowinsynthesis"
    echo "set_option -output_base_name arcade_hw"
    echo "set_option -vhdl_std vhd2008"
    echo "set_option -top_module ARCADE_HW"
    echo "set_option -use_sspi_as_gpio 1"
    echo "set_option -use_mspi_as_gpio 1"
    echo "set_option -gen_verilog_sim_netlist 1"
    echo "run all"
} > build/netlist/netlist.tcl
rm -f build/netlist/impl/pnr/arcade_hw.vo
(cd build/netlist && nice -n 15 ../../tools/gowin_slot.sh \
    ../../../../shared/tang/tools/gw_sh.sh netlist.tcl -NSAppSleepDisabled YES \
    < /dev/null > netlist.log 2>&1) || true
VO=build/netlist/impl/pnr/arcade_hw.vo
[ -s $VO ] && grep -q '^endmodule' $VO ||
    { echo "no netlist: see build/netlist/netlist.log" >&2; exit 1; }
if grep -E '^ERROR' build/netlist/netlist.log | grep -v PR; then
    echo "unexpected Gowin error: see build/netlist/netlist.log" >&2; exit 1
fi
cp $VO $OUT/arcade_hw.vo
python3 tools/netlist_fast.py $OUT/arcade_hw.vo $OUT/arcade_hw_fast.v ARCADE_HW $OUT/prims_all.v
# prims.v: the same without block RAM, for sim/fast_bram.v
NETLIST_OWN_MODELS="SDPB SP" python3 tools/netlist_fast.py $OUT/arcade_hw.vo \
    $OUT/arcade_hw_fast.v ARCADE_HW $OUT/prims.v > /dev/null
stamp > $OUT/stamp
