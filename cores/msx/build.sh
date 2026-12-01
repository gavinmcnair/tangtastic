#!/bin/sh
# Builds the MSX core with Gowin, checks it (no EX3638, JTAG pins left alone, timing met,
# exceptions cover only what msx.sdc says, SDRAM registers in the I/O cells) and leaves it in
# $OUT/msx.bin (OUT=out unless set); fails otherwise. Does not touch deploy/ or any hardware.
#   SLOT_DIR=/tmp/gowin-slots-overnight sh ../spectrum/tools/gowin_slot.sh nice -n 15 ./build.sh
# Needs upstream/ (git clone --branch standalone https://github.com/RetroSilicon/MSXnano upstream, at 38eb7cd).
set -eu
cd "$(dirname "$0")"
[ -f upstream/fpga/top.v ] || { echo "no upstream/: see the header of this script" >&2; exit 1; }
python3 tools/make_rtl.py
python3 tools/make_config.py
OUT=${OUT:-out}                      # where the checked bitstream and reports go
free_kb=$(df -k . | awk 'NR==2 {print $4}')
[ "$free_kb" -gt 819200 ] || { echo "less than 800 MB free, not building" >&2; exit 1; }
rm -rf impl; mkdir -p "$OUT"
if ! ../../shared/tang/tools/gw_sh.sh build.tcl -NSAppSleepDisabled YES < /dev/null > $OUT/build.log 2>&1; then
    echo "build failed, see $OUT/build.log" >&2; exit 1
fi
if grep -E '^ERROR|Cannot open file|can.t open file' $OUT/build.log; then exit 1; fi
[ -f impl/pnr/msx.fs ] || { echo "no bitstream, see $OUT/build.log" >&2; exit 1; }
rm -f $OUT/msx.bin $OUT/msx.unchecked.bin
python3 ../../shared/tang/tools/fs_to_bin.py impl/pnr/msx.fs $OUT/msx.unchecked.bin
cmp -s $OUT/msx.unchecked.bin impl/pnr/msx.bin || echo "note: differs from Gowin's own .bin"
cp impl/pnr/msx.rpt.txt $OUT/resources.rpt.txt
cp impl/pnr/msx_tr_content.html $OUT/timing.html
n=$(grep -c 'EX3638' $OUT/build.log || true); echo "EX3638 warnings: $n"
[ "$n" -eq 0 ] || { echo "a signal is used before its declaration, see $OUT/build.log" >&2; exit 1; }
grep 'JTAG regular_io' impl/pnr/device.cfg
grep -q 'JTAG regular_io = false' impl/pnr/device.cfg || { echo "JTAG pins were turned into I/O" >&2; exit 1; }
if grep -E 'TA[0-9]{4}' $OUT/build.log | grep -v -E 'TA1117.*clock_audio' ; then echo "timing constraint warnings, see above" >&2; exit 1; fi
python3 tools/check_timing.py impl/pnr/msx_tr_content.html || { echo "TIMING NOT MET (see $OUT/timing.html)" >&2; exit 1; }
python3 tools/check_exceptions.py impl/pnr/msx_tr_content.html
python3 tools/iocheck.py impl/pnr/msx_tr_content.html
python3 tools/check_roms.py $OUT/msx.unchecked.bin > $OUT/check_roms.log 2>&1 || { cat $OUT/check_roms.log >&2; exit 1; }
mv $OUT/msx.unchecked.bin $OUT/msx.bin
cp impl/pnr/msx.vo $OUT/msx.vo
echo "$OUT/msx.bin: $(wc -c < $OUT/msx.bin | tr -d ' ') bytes, $(shasum -a 256 $OUT/msx.bin | cut -c1-12)"
