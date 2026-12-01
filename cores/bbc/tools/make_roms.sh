#!/bin/sh
# The Model B's 256 KB ROM image, made by upstream's own script from the ROMs
# in upstream/roms: the first half of its combined MMFS image, which is what
# its Tang Nano 20K multiboot build puts in flash for the Beeb.
# Result: gen/beeb_roms.bin (and gen/beeb_roms.hex for the simulations)
set -e
cd "$(dirname "$0")/.."
WORK=gen/roms_work
rm -rf "$WORK"
mkdir -p "$WORK"
cp -R upstream/roms/bbcb upstream/roms/m128 upstream/roms/generic upstream/roms/tube \
      upstream/roms/make_rom_image_tangnano.sh "$WORK"/
( cd "$WORK" && bash make_rom_image_tangnano.sh > make.log )
head -c 262144 "$WORK/tmp/tang_image_combined_MMFS.bin" > gen/beeb_roms.bin
rm -rf "$WORK"
python3 -I - <<'PY'
import hashlib, pathlib
data = pathlib.Path("gen/beeb_roms.bin").read_bytes()
roms = pathlib.Path("upstream/roms")
slots = {4: "bbcb/os12.rom", 7: "tube/tube120.rom",
         8: "bbcb/MMFS/M/SWMMFS.rom", 14: "bbcb/ram_master_v6.rom",
         15: "bbcb/basic2.rom"}
assert len(data) == 262144, "ROM image is not 256 KB"
for slot in range(16):
    part = data[slot * 16384:(slot + 1) * 16384]
    want = (roms / slots.get(slot, "generic/blank.rom")).read_bytes()
    assert part == want, f"slot {slot} is not {slots.get(slot, 'blank')}"
assert data[0x13ffd] >= 0xc0 and data[0x13ffd] != 0xff, "no OS reset vector"
pathlib.Path("gen/beeb_roms.hex").write_text("".join(f"{b:02x}\n" for b in data))
for slot, name in sorted(slots.items()):
    print(f"  slot {slot:2d}  {name}")
print("gen/beeb_roms.bin sha256", hashlib.sha256(data).hexdigest())
PY
