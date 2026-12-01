#!/bin/sh
# Builds the menu core: the program, then the bitstream with Gowin. The result
# is out/loader.bin, with out/loader.sum beside it for the server. Nothing here
# touches any hardware.
# Needs Gowin (see docs/building.md), Python 3, and llvm and lld for RISC-V
# (LLVM=/path/to/llvm/bin LLD=/path/to/ld.lld if not Homebrew's llvm@21).
set -e
cd "$(dirname "$0")"
python3 tools/make_config.py
fw/build.sh
rm -rf impl
../../shared/tang/tools/gw_sh.sh build.tcl < /dev/null > build.log 2>&1 || { echo "build failed, see build.log" >&2; exit 1; }
if grep -E '^ERROR|Cannot open file' build.log; then exit 1; fi
mkdir -p out
rm -f out/loader.bin                  # Gowin's output is read-only
cp impl/pnr/loader.bin out/loader.bin
chmod u+w out/loader.bin
python3 tools/check_bitstream.py out/loader.bin gen/fw.bin gen/font.bin config.xml
python3 tools/check_timing.py impl/pnr/loader_tr_content.html
grep -q 'set JTAG regular_io = false' impl/pnr/device.cfg
python3 tools/release.py --sum out/loader.bin "$(cat BUILD_NUMBER)"
echo "built out/loader.bin ($(wc -c < out/loader.bin | tr -d ' ') bytes)"
