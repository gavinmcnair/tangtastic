#!/bin/sh
# Puts the built core and this project's own test cartridge into deploy/, laid
# out as the web server's cores/ folder. Run after build.sh. Copies nothing
# else: no commercial game goes into deploy/.
set -eu
cd "$(dirname "$0")/.."
[ -f out/md.bin ] || { echo "out/md.bin missing: run ./build.sh first" >&2; exit 1; }
md="deploy/Mega Drive"
rm -rf deploy
mkdir -p "$md/disk/Tests" deploy/extras
cp out/md.bin "$md/boot.core"
python3 tools/make_testrom.py "$md/disk/Tests/Core Test.md" > /dev/null
# an empty 64 KB save file, to copy to the card and choose as "Save file"
python3 -c "open('deploy/extras/blank.sav','wb').write(b'\xff'*65536)"
cp upstream/genthang/LICENSE "$md/GPL-3.0.txt"
cat > "$md/LICENCES.txt" <<'TXT'
boot.core: the Mega Drive FPGA core. Built from Gen Thang (GPL-3.0, itself from
MDTang and Genesis_MiSTer) with FX68K, JT12 and JT89 (GPL-3.0), T80, VDP and
I/O (BSD style), an HDMI encoder (MIT / Apache-2.0), a mixer from mega20k
(GPL-3.0-or-later), and MiSTle's SPI and SD modules (sd_rw, sdcmd_ctrl GPL-3.0
by origin; mcu_spi and sd_card carry NO licence). Text of the GPL beside this
file; details and sources: genesis/LICENCES.md. Do not publish it without
sorting the unlicensed files out.

disk/Tests/Core Test.md: written for this project (tools/make_testrom.py),
released into the public domain under CC0 1.0. Character shapes: the public
domain "font8x8" set. It contains no Sega code; "SEGA MEGA DRIVE" in its header
is the text the cartridge format uses.
TXT
( cd deploy && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | while read -r f; do shasum -a 256 "$f"; done > SHA256SUMS )
find deploy -type f | LC_ALL=C sort
