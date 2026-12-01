#!/usr/bin/env python3
"""Builds the Pac-Man core's game file from the user's own MAME set.

    make_arc.py ZIP_OR_DIR OUTDIR [NAME]        -> OUTDIR/NAME.arc ("Pac-Man")
    make_arc.py --selftest FILE.arc             checks a game file's layout

ZIP_OR_DIR is pacman.zip (or a folder holding the ten files), read only.
Nothing is downloaded and nothing in the input is changed. Each file is found
by its MAME name (the alternative names of the Midway set's merged PROMs are
accepted), its size is checked, and its CRC32 against the 'pacman' set of
MAME 0.289. A file with the right name and size but another CRC (a Puckman
or other variant set) is accepted with a warning: the machine is the same, the
program is not the one verified.

A game file is a 16 byte header, "ARC1" and the game number (3), then the
0x6320 bytes the core writes into its memories, in the core's address order:

    0000-3FFF  pacman.6e 6f 6h 6j     CPU program
    4000-4FFF  pacman.5e              tiles
    5000-5FFF  pacman.5f              sprites
    6000-601F  82s123.7f              colour table
    6020-611F  82s126.4a              colour map
    6120-621F  82s126.1m              sound wave table
    6220-631F  82s126.3m              sound wave table
"""
import pathlib
import struct
import sys
import zipfile
import zlib

IMAGE = 0x6320
GAME = 3
# (address, size, CRC32 in MAME's 'pacman', names)
CHIPS = [
    (0x0000, 0x1000, 0xc1e6ab10, ["pacman.6e"]),
    (0x1000, 0x1000, 0x1a6fb2d4, ["pacman.6f"]),
    (0x2000, 0x1000, 0xbcdd1beb, ["pacman.6h"]),
    (0x3000, 0x1000, 0x817d94e3, ["pacman.6j"]),
    (0x4000, 0x1000, 0x0c944964, ["pacman.5e"]),
    (0x5000, 0x1000, 0x958fedf9, ["pacman.5f"]),
    (0x6000, 0x0020, 0x2fc650bd, ["82s123.7f", "pm1-1.7f"]),
    (0x6020, 0x0100, 0x3eb3a8e4, ["82s126.4a", "pm1-4.4a"]),
    (0x6120, 0x0100, 0xa9cc86bf, ["82s126.1m", "pm1-3.1m"]),
    (0x6220, 0x0100, 0x77245b66, ["82s126.3m", "pm1-2.3m"]),
]


def load(src):
    src = pathlib.Path(src)
    if src.is_dir():
        return {p.name.lower(): p.read_bytes() for p in src.iterdir() if p.is_file()}
    with zipfile.ZipFile(src) as z:
        return {pathlib.Path(n).name.lower(): z.read(n) for n in z.namelist()
                if not n.endswith("/")}


def build(src):
    files = load(src)
    by_crc = {zlib.crc32(d): d for d in files.values()}
    image = bytearray([0xff]) * IMAGE
    missing, warnings = [], []
    for addr, size, crc, names in CHIPS:
        data = by_crc.get(crc)
        if data is None:
            for n in names:
                if n in files and len(files[n]) == size:
                    data = files[n]
                    warnings.append(f"{names[0]}: CRC {zlib.crc32(data):08x}, MAME's "
                                    f"pacman set has {crc:08x} (a variant set: taken by name)")
                    break
        if data is None or len(data) != size:
            missing.append(f"{names[0]} ({size} bytes, CRC {crc:08x})")
            continue
        image[addr:addr + size] = data
    if missing:
        sys.exit("not in the set: " + ", ".join(missing))
    for w in warnings:
        print("warning:", w, file=sys.stderr)
    return b"ARC1" + bytes([GAME]) + bytes(11) + bytes(image)


def selftest(path):
    d = pathlib.Path(path).read_bytes()
    assert d[:4] == b"ARC1" and d[4] == GAME, "header"
    assert len(d) == 16 + IMAGE, f"size {len(d)}"
    for addr, size, crc, names in CHIPS:
        got = zlib.crc32(d[16 + addr:16 + addr + size])
        print(f"{names[0]:10s} at {addr:04x} {size:5d} bytes CRC {got:08x}",
              "ok" if got == crc else "(not the MAME pacman set's)")


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--selftest":
        selftest(sys.argv[2])
    elif len(sys.argv) in (3, 4):
        out = pathlib.Path(sys.argv[2])
        out.mkdir(parents=True, exist_ok=True)
        name = sys.argv[3] if len(sys.argv) == 4 else "Pac-Man"
        data = build(sys.argv[1])
        (out / f"{name}.arc").write_bytes(data)
        print(f"{out / (name + '.arc')}: {len(data)} bytes")
    else:
        sys.exit(__doc__)
