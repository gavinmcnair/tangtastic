#!/bin/sh
# Builds the Game Boy core with Gowin and leaves checked bitstreams in out/.
#   ./build.sh [--no-sim] [--480]
# The simulations are not part of this repository.
# --480 builds the 720x480 variant (out/gameboy480.bin) instead of 720p.
# GOWIN_SLOTS=<folder> makes it wait for one of the shared build slots there.
# Nothing here touches any hardware.
set -eu
cd "$(dirname "$0")"
sim=0
video=720
for a in "$@"; do
    case $a in
        --no-sim) sim=0 ;;
        --480) video=480 ;;
        *) echo "usage: $0 [--no-sim] [--480]" >&2; exit 2 ;;
    esac
done

if [ $sim = 1 ]; then
    ./sim/run.sh || { echo "simulation failed" >&2; exit 1; }
fi

dir=build/gowin$video
name=gameboy
[ $video = 480 ] && name=gameboy480
rm -rf "$dir"
mkdir -p "$dir" out
[ -f vendor/opgbc/rtl/gb_port/boot_rom.hex ] || tools/fetch_upstream.sh
tools/prepare.sh "$dir/src" >/dev/null
if [ $video = 480 ]; then
    { echo '`define VIDEO_480P'; cat rtl/gb_top.sv; } > "$dir/src/gb_top.sv"
fi

echo "Gowin build ($video) ..."
(cd "$dir" && ../../tools/gowin_slot.sh ../../build.tcl $video > build.log 2>&1) ||
    { echo "gw_sh failed, see $dir/build.log" >&2; exit 1; }

# Gowin neither stops on errors in all cases nor on missing memory files
if grep -E '^ERROR|Cannot open file' "$dir/build.log"; then
    echo "errors in $dir/build.log" >&2
    exit 1
fi
# a signal used before its declaration silently becomes a disconnected net
if grep -E 'EX3638' "$dir/build.log"; then
    echo "implicitly declared signals, see patches/zz_declaration_order.patch" >&2
    exit 1
fi
[ -f "$dir/impl/pnr/gb.fs" ] || { echo "no bitstream, see $dir/build.log" >&2; exit 1; }

python3 -I ../../shared/tang/tools/fs_to_bin.py "$dir/impl/pnr/gb.fs" "out/$name.bin"
cmp "out/$name.bin" "$dir/impl/pnr/gb.bin" ||
    { echo "fs_to_bin.py and Gowin's .bin differ" >&2; exit 1; }
python3 -I tools/check_bitstream.py "out/$name.bin" "$dir/build.log" "$dir/src"
python3 -I tools/check_timing.py "$dir/impl/pnr/gb_tr_content.html"
mkdir -p out/reports
cp "$dir/impl/pnr/gb.rpt.txt" "out/reports/$name.rpt.txt"
cp "$dir/impl/pnr/gb_tr_content.html" "out/reports/$name.timing.html"
cp "$dir/build.log" "out/reports/$name.build.log"
echo "built out/$name.bin ($(wc -c < "out/$name.bin" | tr -d ' ') bytes, sha256 $(shasum -a 256 "out/$name.bin" | cut -c1-16)...)"
