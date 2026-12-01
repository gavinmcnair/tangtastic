#!/bin/sh
# Builds the core with Gowin, checks it and fills deploy/ (a .candidate).
# Touches no hardware.
# The simulations are separate: sim/run.sh (tapes), sim/sound_test.sh (sound).
set -eu
cd "$(dirname "$0")"
tools/gowin_build.sh
if grep -E "^ERROR|Cannot open file|can.t open file" out/build.log; then exit 1; fi
if grep EX3638 out/build.log | grep -E "'(fl_|trap|sdram_dout|osd_sound|snd_|audio)"; then
    echo "FAIL: a new signal is used before it is declared" >&2; exit 1; fi
grep -q "^set JTAG regular_io = false" impl/pnr/device.cfg ||
    { echo "FAIL: the JTAG pins are not left as JTAG" >&2; exit 1; }
python3 -I ../../shared/tang/tools/fs_to_bin.py impl/pnr/zxspectrum_nano20k.fs out/spectrum.unchecked.bin
cmp out/spectrum.unchecked.bin impl/pnr/zxspectrum_nano20k.bin ||
    { echo "FAIL: fs_to_bin.py differs from Gowin's .bin" >&2; exit 1; }
size=$(wc -c < out/spectrum.unchecked.bin | tr -d ' ')
[ "$size" -le 913408 ] || { echo "FAIL: $size bytes" >&2; exit 1; }
cp impl/pnr/zxspectrum_nano20k.rpt.txt out/resources.rpt.txt
cp impl/pnr/zxspectrum_nano20k_tr_content.html out/timing.html
cp impl/pnr/device.cfg out/device.cfg
python3 -I tools/check_timing.py out/timing.html
cp out/spectrum.unchecked.bin out/spectrum.bin
mkdir -p "deploy/ZX Spectrum"
# a candidate: boot.core beside it stays the published core until somebody
# publishes this one
cp out/spectrum.bin "deploy/ZX Spectrum/boot.core.candidate"
cp LICENCES.md "deploy/ZX Spectrum/LICENCES.txt"
echo "deploy/ZX Spectrum/boot.core.candidate: $size bytes"
shasum -a 256 "deploy/ZX Spectrum/boot.core.candidate"
