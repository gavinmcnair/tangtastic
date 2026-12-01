#!/bin/sh
# gen/netlist/t80_fast.v: Gowin translates the T80 VHDL that is built into its
# Verilog simulation netlist and tools/netlist_fast.py (from zx81/) rewrites it
# for speed. No VHDL simulator is needed. Gowin ends with "Failed to place ...
# IOBUF(s)" (more signals than pins); the netlist is written all the same.
set -eu
cd "$(dirname "$0")/.."
OUT=gen/netlist
[ -f $OUT/t80_fast.v ] && exit 0
mkdir -p build/t80 $OUT
(cd build/t80 && ../../tools/gowin_slot.sh nice -n 15 ../../../../shared/tang/tools/gw_sh.sh \
    ../../tools/t80_netlist.tcl -NSAppSleepDisabled YES < /dev/null > ../t80_netlist.log 2>&1) || true
VO=build/t80/impl/pnr/t80.vo
[ -s $VO ] && grep -q '^endmodule' $VO || { echo "no netlist: build/t80_netlist.log" >&2; exit 1; }
python3 -I tools/netlist_fast.py $VO $OUT/t80_fast.v t80_wrap
