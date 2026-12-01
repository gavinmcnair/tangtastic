#!/bin/sh
# Puts the built core and this project's own test cartridges into deploy/, laid
# out as the web server's cores/ folder. Run after build.sh. Copies nothing
# else: only files this project made are redistributable here.
set -eu
cd "$(dirname "$0")/.."
[ -f out/sms.bin ] || { echo "out/sms.bin missing: run ./build.sh first" >&2; exit 1; }
python3 tools/make_testroms.py gen/roms > /dev/null
rm -rf deploy
sms="deploy/Master System"
gg="deploy/Game Gear"
mkdir -p "$sms/disk/Tests" "$gg/disk/Tests" deploy/extras
cp out/sms.bin "$sms/boot.core"
cp out/sms.bin "$gg/boot.core"
cp gen/roms/smsdiag.sms "$sms/disk/Tests/SMS Diagnostics.sms"
cp gen/roms/codemasters.sms "$sms/disk/Tests/Mapper Test Codemasters.sms"
cp gen/roms/korean.sms "$sms/disk/Tests/Mapper Test Korean.sms"
cp gen/roms/msx.sms "$sms/disk/Tests/Mapper Test MSX.sms"
cp gen/roms/ggdiag.gg "$gg/disk/Tests/GG Diagnostics.gg"
# an empty 32 KB save file, to copy to the card and choose as "Save RAM"
python3 - <<'PY'
open("deploy/extras/blank.sav", "wb").write(b"\xff" * 32768)
PY
cat > "deploy/LICENCES.txt" <<'TXT'
Test cartridges (*.sms, *.gg) under "Master System/disk" and
"Game Gear/disk", and extras/blank.sav: written for this project
(tools/make_testroms.py), released into the public domain under CC0 1.0
(https://creativecommons.org/publicdomain/zero/1.0/). Their 8x8 character
shapes are the public domain "font8x8" set. They contain no Sega code or data
apart from the 8 byte "TMR SEGA" header signature the format uses.

boot.core: the FPGA core. It is built from sources under several licences
(GPL-3.0, BSD style, MIT/Apache-2.0, files with no stated licence, and an FM
sound unit whose licence forbids commercial use): see ../README.md, section
"Licences". Do not publish it without sorting those out.
TXT
( cd deploy && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | xargs -I{} shasum -a 256 "{}" > SHA256SUMS )
find deploy -type f | sort
