#!/bin/sh
# Copies what backs the README's claims from the (disposable) build and
# simulation folders into evidence/: build reports, test and game logs, picture
# sheets, MAME comparisons. Keeps no game data except pictures.
set -eu
cd "$(dirname "$0")/.."
E=evidence
mkdir -p $E/build $E/tests $E/games $E/pictures
cp out/resources.rpt.txt out/timing.html out/device.cfg out/pins.html $E/build/
shasum -a 256 out/md.bin > $E/build/md.bin.sha256
[ -f sim/out/run_sh.log ] && cp sim/out/run_sh.log $E/tests/
for d in sim/out/tests/*/; do
    n=$(basename "$d")
    [ -f "$d/run.log" ] && grep -v '^sd_card' "$d/run.log" > "$E/tests/$n.log"
done
for n in z0 z1 z2; do
    [ -f sim/out/tests/screens/$n.ppm ] &&
        python3 tools/ppm2png.py sim/out/tests/screens/$n.ppm $E/pictures/screen_$n.png
done
for f in sim/out/tests/osd/screen_*.ppm; do
    [ -f "$f" ] && python3 tools/ppm2png.py "$f" $E/pictures/screen_overlay.png
done
for d in sim/out/games/*/; do
    n=$(basename "$d")
    [ -f "$d/run.log" ] && grep -v '^sd_card' "$d/run.log" > "$E/games/$n.log"
done
for f in sim/out/games/*_sheet.png sim/out/games/*_vs_mame.png; do
    [ -f "$f" ] && cp "$f" $E/pictures/
done
for f in sim/out/games/*_vs_mame.txt sim/out/games/*_serial_vs_mame.txt; do
    [ -f "$f" ] && cp "$f" $E/games/
done
du -sh $E
