#!/bin/sh
# Runs the system test, builds the core with Gowin and leaves it in out/pce.bin,
# checked, then fills deploy/. Touches no hardware.
#
#   ./build.sh            (SKIP_SIM=1 leaves the test out; the long
#                          simulations are sim/verilate.sh and sim/games.sh)
set -eu
cd "$(dirname "$0")"
tools/prepare.sh
mkdir -p out
free_kb=$(df -k . | awk 'NR==2 {print $4}')
[ "$free_kb" -gt 1572864 ] || { echo "less than 1.5 GB free, not building" >&2; exit 1; }

rm -rf impl out/pce.bin
# -NSAppSleepDisabled stops macOS putting the windowless tool to sleep on a
# busy machine; build.tcl ignores the words.
if ! tools/gowin_slot.sh nice -n 15 ../../shared/tang/tools/gw_sh.sh build.tcl -NSAppSleepDisabled YES \
        < /dev/null > out/build.log 2>&1; then
    echo "build failed, see out/build.log" >&2; exit 1
fi
if grep -E "^ERROR|Cannot open file|can.t open file" out/build.log; then exit 1; fi
[ -f impl/pnr/pce.fs ] || { echo "no bitstream, see out/build.log" >&2; exit 1; }
python3 -I tools/check_log.py out/build.log

cp impl/pnr/pce.rpt.txt out/resources.rpt.txt
cp impl/pnr/pce_tr_content.html out/timing.html
cp impl/pnr/device.cfg out/device.cfg
mkdir -p gen && cp impl/gwsynthesis/pce.vg gen/pce_synth.vg    # for sim/netlist
grep -q "^set JTAG regular_io = false" impl/pnr/device.cfg ||
    { echo "FAIL: the JTAG pins are not left as JTAG" >&2; exit 1; }

# out/pce.bin appears only if every check passes
python3 -I ../../shared/tang/tools/fs_to_bin.py impl/pnr/pce.fs out/pce.unchecked.bin
cmp out/pce.unchecked.bin impl/pnr/pce.bin ||
    { echo "FAIL: fs_to_bin.py differs from Gowin's .bin" >&2; exit 1; }
size=$(wc -c < out/pce.unchecked.bin | tr -d ' ')
[ "$size" -le 913408 ] || { echo "FAIL: $size bytes, too large for the staging slot" >&2; exit 1; }
python3 -I tools/check_timing.py impl/pnr/pce_tr_content.html
python3 -I tools/iocheck.py impl/pnr/pce_tr_content.html   # SDRAM registers in the I/O cells
mv out/pce.unchecked.bin out/pce.bin
echo "out/pce.bin: $size bytes, no timing violations"
rm -rf impl
