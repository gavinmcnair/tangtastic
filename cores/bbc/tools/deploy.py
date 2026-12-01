#!/usr/bin/env python3
"""Fills deploy/BBC Micro/ as the web server lays a system out:
    boot.core.candidate               the bitstream just built
    boot.core                         never written here (see below)
    flash_layout/<name>_0x600000.rom  the ROM image the core reads from flash
    disk/                             disc images from upstream, and our own
A new build is only ever a candidate: boot.core is the copy that has been tried
on the board, and a person replaces it by hand. Nothing is deleted, and what is
about to be replaced is first copied to builds/ (tools/keep_builds.py).
Nothing is copied to any board or server."""
import os
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(root / "tools"))
import keep_builds  # noqa: E402
import mkdisk  # noqa: E402

FLASH_ADDRESS = 0x600000
system = root / "deploy" / "BBC Micro"
core = (root / "out/bbc.bin").read_bytes()
roms = (root / "gen/beeb_roms.bin").read_bytes()
assert core and roms, "empty build output"


def put(path, data):
    """Writes a file whole or not at all."""
    part = path.with_name(path.name + ".part")
    part.write_bytes(data)
    os.replace(part, path)


keep_builds.keep_all(root)          # stops here if a copy cannot be made
(system / "flash_layout").mkdir(parents=True, exist_ok=True)
(system / "disk").mkdir(exist_ok=True)

working = system / "boot.core"
if working.exists() and working.read_bytes() == core:
    print("  the new build equals deploy/BBC Micro/boot.core; no candidate written")
else:
    put(system / "boot.core.candidate", core)
    print("  the new build is deploy/BBC Micro/boot.core.candidate; boot.core is unchanged")
put(system / "flash_layout" / f"beeb_mmfs_0x{FLASH_ADDRESS:06x}.rom", roms)

# the address the core reads must be the one in the file's name
loader = (root / "rtl/bbc_io.v").read_text()
assert f"FLASH_ADDR = 24'h{FLASH_ADDRESS:06x}" in loader, "address differs from rtl/bbc_io.v"

disk = system / "disk"
# upstream's own test discs (src: upstream/test/local), padded to full size
for name, source in (("Upstream 1MHzE test.ssd", "1MHzE.ssd"),
                     ("Upstream VideoNuLA test.ssd", "nulatest.ssd")):
    data = (root / "upstream/test/local" / source).read_bytes()
    put(disk / name, data.ljust(mkdisk.SSD_SIZE, b"\0"))

# ours: a disc to save on, and a two sided one
blank = mkdisk.side("SAVES", [])
(disk / "Blank disc.ssd").write_bytes(blank)
(disk / "Blank double sided disc.dsd").write_bytes(mkdisk.interleave(blank, blank))
boot = (b"*BASIC\r"
        b"MODE 7\r"
        b"PRINT '\"BBC Micro on the Tang Nano 20K\"\r"
        b"PRINT '\"This disc started by itself.\"\r"
        b"PRINT \"Type *CAT to list a disc,\"\r"
        b"PRINT \"*SAVE and *LOAD to try writing.\"\r"
        b"PRINT \"F11 is BREAK, Shift+F11 boots.\"'\r")
(disk / "Welcome.ssd").write_bytes(
    mkdisk.side("WELCOME", [("$.!BOOT", boot, 0, 0)], mkdisk.BOOT["exec"]))

# the loader lists "!..." first, without the "!"; a ".core" entry starts the
# system with drives 0 and 1 emptied (system/firmware/src/menu.c): BBC BASIC
(disk / "!BBC BASIC.core").write_bytes(
    b"starts the BBC Micro with its drives empty: BBC BASIC\n")

for path in sorted(system.rglob("*")):
    if path.is_file():
        print(f"  {path.relative_to(root)}  {path.stat().st_size}")
