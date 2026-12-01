#!/bin/sh
# Builds the core with Gowin and leaves it in out/md.bin, checked. Touches no
# hardware. Fetches the pinned sources if upstream/ is missing.
#
#   ./build.sh                 build and check
#   ./build.sh --sim           first run all simulations (sim/verilate.sh and
#                              sim/run.sh, about ten minutes)
#
# tools/gowin.sh takes one of the Mac's two Gowin slots and refuses to run with
# less than 1.5 GB free. out/md.bin appears only if every check passes.
set -eu
cd "$(dirname "$0")"
if [ "${1:-}" = --sim ]; then
    sim/verilate.sh
    sim/run.sh
fi
tools/prepare.sh
mkdir -p out
rm -f out/md.bin out/md.unchecked.bin
tools/gowin.sh . build.tcl "$PWD/out/build.log" || { echo "build failed, see out/build.log" >&2; exit 1; }

# Gowin does not fail when it should
if grep -E '^ERROR|Cannot open file|can.t open file' out/build.log; then exit 1; fi
if grep -E 'EX3638' out/build.log; then
    echo "a signal is used before its declaration (may be silently disconnected)" >&2; exit 1
fi
[ -f impl/pnr/md.fs ] || { echo "no bitstream, see out/build.log" >&2; exit 1; }
grep -q '^set JTAG regular_io = false' impl/pnr/device.cfg ||
    { echo "the JTAG pins are not left as JTAG" >&2; exit 1; }
python3 ../../shared/tang/tools/fs_to_bin.py impl/pnr/md.fs out/md.unchecked.bin
cmp -s out/md.unchecked.bin impl/pnr/md.bin ||
    { echo "fs_to_bin.py does not reproduce Gowin's .bin" >&2; exit 1; }
size=$(wc -c < out/md.unchecked.bin | tr -d ' ')
[ "$size" = 907418 ] || { echo "bitstream is $size bytes, want 907418" >&2; exit 1; }
python3 tools/check_config_rom.py out/md.unchecked.bin gen/config.hex
cp impl/pnr/md.rpt.txt out/resources.rpt.txt
cp impl/pnr/md.pin.html out/pins.html
cp impl/pnr/md_tr_content.html out/timing.html
cp impl/pnr/device.cfg out/device.cfg
python3 tools/check_timing.py impl/pnr/md_tr_content.html
mv out/md.unchecked.bin out/md.bin
shasum -a 256 out/md.bin
echo "out/md.bin: $size bytes, configuration present, JTAG pins untouched, no timing violations"
