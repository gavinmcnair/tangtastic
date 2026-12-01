#!/bin/sh
# Builds the PDP-11 core with Gowin from the pinned upstream commit plus
# patches/, checks it, and leaves deploy/PDP-11/boot.core.candidate.
# Touches no hardware. Needs the clone in upstream/PDP2011Nano.
set -eu
cd "$(dirname "$0")"
ROOT=$(pwd)
COMMIT=25e71c679bdac8b7254f37ce2d1ce0985586d82a   # branch tn20k-improve-and-tc11, 2026-11-29 (not a release)
free_kb=$(df -k . | awk 'NR==2 {print $4}')
[ "$free_kb" -gt 1572864 ] || { echo "less than 1.5 GB free, not building" >&2; exit 1; }
dir=$ROOT/build/gowin
rm -rf "$dir" out/pdp11.bin
mkdir -p "$dir" out
git -C upstream/PDP2011Nano archive "$COMMIT" src |
    tar x -C "$dir"
for p in patches/*.patch; do
    patch -d "$dir" -p1 -s < "$p"
done
src=$dir/src
cp rtl/disk_guard.v "$src/misc/"
# one Gowin build at a time on this Mac, and only when it is not busy
while pgrep -f 'IDE/bin/gw_sh' >/dev/null ||
      [ "$(sysctl -n vm.loadavg | awk '{print int($2 + 0.999)}')" -gt 9 ]; do
    sleep 30
done
if ! (cd "$src" && SLOT_DIR=${SLOT_DIR:-/tmp/gowin-slots-overnight} \
        sh "$ROOT/../spectrum/tools/gowin_slot.sh" nice -n 15 "$ROOT/../../shared/tang/tools/gw_sh.sh" \
        scripts/build.tcl -NSAppSleepDisabled YES < /dev/null > "$ROOT/out/build.log" 2>&1); then
    echo "build failed, see out/build.log" >&2; grep -E '^ERROR' out/build.log | head >&2; exit 1
fi
if grep -E '^ERROR|Cannot open file|can.t open file' out/build.log; then exit 1; fi
if grep EX3638 out/build.log; then exit 1; fi
pnr=$src/impl/pnr
[ -f "$pnr/pdp11.fs" ] || { echo "no bitstream, see out/build.log" >&2; exit 1; }
python3 -I ../../shared/tang/tools/fs_to_bin.py "$pnr/pdp11.fs" out/unchecked.bin
cmp -s out/unchecked.bin "$pnr/pdp11.bin" || echo "note: differs from Gowin's own .bin"
cp "$pnr/pdp11.rpt.txt" out/resources.rpt.txt
cp "$pnr/pdp11_tr_content.html" out/timing.html
cp "$pnr/pdp11.pin.html" out/pins.html
cp "$pnr/device.cfg" out/device.cfg
grep -q '^set JTAG regular_io = false' out/device.cfg ||
    { echo "the JTAG pins are not left as JTAG: see out/device.cfg" >&2; exit 1; }
grep -a -q '^//JTAGAsRegularIO: OFF' "$pnr/pdp11.fs" ||
    { echo "bitstream header: JTAG is not left alone" >&2; exit 1; }
size=$(wc -c < out/unchecked.bin | tr -d ' ')
[ "$size" -le 913408 ] || { echo "bitstream of $size bytes is too large" >&2; exit 1; }
python3 -I tools/check_menu.py "$src/misc/pdp2011nano_xml.hex"
python3 -I tools/check_timing.py out/timing.html
mv out/unchecked.bin out/pdp11.bin
mkdir -p deploy/PDP-11
cp out/pdp11.bin deploy/PDP-11/boot.core.candidate
(cd deploy && find PDP-11 -type f -exec shasum -a 256 {} + | sort -k 2 > SHA256SUMS && cat SHA256SUMS)
echo "out/pdp11.bin: $size bytes, no timing violations, JTAG pins left alone"
