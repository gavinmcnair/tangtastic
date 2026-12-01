#!/bin/sh
# deploy/ZX81/: what goes into the server's cores/ folder.
set -e
cd "$(dirname "$0")/.."
OUT=deploy/ZX81
rm -rf deploy
mkdir -p "$OUT/disk"
cp out/zx81.bin "$OUT/boot.core"
chmod 644 "$OUT/boot.core"
# the loader's "start with nothing in the drives" entry, listed first
printf 'starts the ZX81 with no tape: the BASIC prompt\n' > "$OUT/disk/!ZX81 BASIC.core"
python3 - <<'EOF'
import pathlib, sys
sys.path.insert(0, "tools")
import mkp
names = {"welcome": "Welcome", "keyboard": "Keyboard test", "meteors": "Meteors",
         "sound": "Sound test (ZON X-81)", "udg": "User graphics (Low RAM 8KB)"}
for source, name in names.items():
    data = mkp.p_file(pathlib.Path("software", source + ".bas").read_text())
    pathlib.Path("deploy/ZX81/disk", name + ".p").write_bytes(data)
EOF
cp software/LICENCE.txt "$OUT/LICENCE.txt"
(cd deploy && find . -type f ! -name SHA256SUMS | sort | tr '\n' '\0' |
    xargs -0 shasum -a 256 > SHA256SUMS)
echo "deploy/ZX81 made"
