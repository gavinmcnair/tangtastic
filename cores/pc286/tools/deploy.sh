#!/bin/sh
# Checks the Gowin build in build/gowin and, if it passes, fills deploy/ from it and
# from the disk images in build/disks and build/gamedisk. Used by build.sh; touches no
# hardware. Copyright (C) 2026. GPL-3.0-or-later.
set -e
cd "$(dirname "$0")/.."
# Gowin does not fail when it should
if grep -E '^ERROR|Cannot open file|EX3988' build/gowin.log; then exit 1; fi
if grep -E 'EX3638' build/gowin.log; then
    echo "a signal is used before its declaration" >&2; exit 1
fi
P=build/gowin/impl/pnr
# the next core is loaded over JTAG: the pins must stay JTAG
grep -q '^set JTAG regular_io = false' $P/device.cfg ||
    { echo "JTAG pins are not JTAG: no core could be loaded after this one" >&2; exit 1; }
python3 -I ../loader/tools/check_timing.py $P/pc286_tr_content.html
if [ -f $P/pc286.fs ]; then          # the project's converter must give the same file
    python3 -I ../../shared/tang/tools/fs_to_bin.py $P/pc286.fs build/fs_to_bin.bin > /dev/null
    cmp build/fs_to_bin.bin $P/pc286.bin || { echo "the .fs and .bin differ" >&2; exit 1; }
    rm -f build/fs_to_bin.bin
fi
SIZE=$(wc -c < $P/pc286.bin | tr -d ' ')
[ "$SIZE" = 907418 ] || { echo "the bitstream is $SIZE bytes, not 907418" >&2; exit 1; }

OUT="deploy/PC 286"
rm -rf deploy
mkdir -p "$OUT/disk" "$OUT/licences"
cp $P/pc286.bin "$OUT/boot.core"
chmod 644 "$OUT/boot.core"
# a name starting with ! is listed first (and shown without it)
cp "build/disks/FreeDOS hard disk.hdd" "$OUT/disk/!FreeDOS hard disk.hdd"
cp "build/disks/FreeDOS boot.img" "$OUT/disk/FreeDOS boot floppy.img"
echo "starts the 286 PC with no disks: choose them in the menu (F12)" > "$OUT/disk/PC with empty drives.core"
if [ -f "build/gamedisk/Monkey Island.hdd" ]; then
    cp "build/gamedisk/Monkey Island.hdd" "$OUT/disk/Monkey Island.hdd"
fi
if [ -f "build/wolfdisk/Wolfenstein 3D.hdd" ]; then
    cp "build/wolfdisk/Wolfenstein 3D.hdd" "$OUT/disk/Wolfenstein 3D.hdd"
fi
cp LICENCES.md "$OUT/licences/LICENCES.md"
cp upstream/286/LICENSE "$OUT/licences/GPL-3.0.txt"
cp upstream/SPK286/LICENSE "$OUT/licences/SPK286-MIT.txt"
cp upstream/286/rtl/board/Apache-2.0.txt "$OUT/licences/Apache-2.0.txt"
cp upstream/286/rtl/board/MIT-hdl-util-hdmi.txt "$OUT/licences/MIT-hdl-util-hdmi.txt"
unzip -p downloads/fdxms286/fdxms286.zip DOC/FDXMS286/LICENSE.TXT > "$OUT/licences/GPL-2.0.txt"
cp $P/pc286.rpt.txt build/pc286.rpt.txt
(cd deploy && find . -type f ! -name SHA256SUMS | sort | tr '\n' '\0' | xargs -0 shasum -a 256 > SHA256SUMS)
# keep the reports and the .bin; the netlist and the text bitstream are large
rm -f $P/pc286.fs $P/pc286.binx $P/pc286.db build/gowin/impl/gwsynthesis/pc286.vg
echo "built $OUT/boot.core ($SIZE bytes) and the disk images in deploy/"
