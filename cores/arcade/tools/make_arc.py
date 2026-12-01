#!/usr/bin/env python3
"""Builds the core's game files from the user's own MAME sets.

    make_arc.py ROMDIR OUTDIR [GAME...] [--samples FILE]

ROMDIR holds galaxian.zip, frogger.zip and dkong.zip (read only). Each chip is
found by its CRC32, so the names inside the zip do not matter. Nothing is
downloaded and nothing is changed in ROMDIR; a missing chip is reported by
name. Without GAME names all three are built.

A game file is a 16 byte header, "ARC1" and the game number, followed by the
bytes the core writes into its ROM memories, in the core's own address order.

Arcade core ("Galaxian.arc", "Frogger.arc"), 0xE020 bytes:

    0000-3FFF program     8000-9FFF sound program (Frogger)
    A000-A7FF graphics 1  C000-C7FF graphics 2      E000-E01F colour PROM

Donkey Kong core ("Donkey Kong.arc"), 0x10000 bytes:

    0000-3FFF program     4000-77FF the jump and stomp sounds (--samples, from
    8000-DFFF graphics    tools/make_dk_samples.py; silence without)
    E000-EFFF sound program                         F000-F4FF colour PROMs

The rest is 0xFF.
"""
import pathlib
import sys
import zipfile
import zlib

# image size of each core's game files
SIZES = {1: 0xE020, 2: 0xE020, 3: 0x10000}
SAMPLES_AT, SAMPLES = 0x4000, 0x3800

# (address, length, CRC32, MAME name)
GAMES = {
    "Galaxian": (1, "galaxian.zip", [
        (0x0000, 0x800, 0x745e2d61, "galmidw.u"),
        (0x0800, 0x800, 0x9c999a40, "galmidw.v"),
        (0x1000, 0x800, 0xb5894925, "galmidw.w"),
        (0x1800, 0x800, 0x6b3ca10b, "galmidw.y"),
        (0x2000, 0x800, 0x1b933207, "7l"),
        # 1h is the high bit of each pixel, which this core takes at C000
        (0xa000, 0x800, 0x7e3f56a2, "1k.bin"),
        (0xc000, 0x800, 0x39fb43a4, "1h.bin"),
        (0xe000, 0x20, 0xc3ac9467, "6l.bpr"),
    ]),
    "Frogger": (2, "frogger.zip", [
        (0x0000, 0x1000, 0x597696d6, "frogger.26"),
        (0x1000, 0x1000, 0xb6e6fcc3, "frogger.27"),
        (0x2000, 0x1000, 0xaca22ae0, "frsm3.7"),
        (0x8000, 0x800, 0xe8ab0256, "frogger.608"),
        (0x8800, 0x800, 0x7380a48f, "frogger.609"),
        (0x9000, 0x800, 0x31d7eb27, "frogger.610"),
        (0xa000, 0x800, 0xf524ee30, "frogger.606"),
        (0xc000, 0x800, 0x05f7d883, "frogger.607"),
        (0xe000, 0x20, 0x413703bf, "pr-91.6l"),
    ]),
    # the layout the MiSTer core's set-up file gives; chips smaller than their
    # place appear twice, as there
    "Donkey Kong": (3, "dkong.zip", [
        (0x0000, 0x1000, 0xba70b88b, "c_5et_g.bin"),
        (0x1000, 0x1000, 0x5ec461ec, "c_5ct_g.bin"),
        (0x2000, 0x1000, 0x1c97d324, "c_5bt_g.bin"),
        (0x3000, 0x1000, 0xb9005ac0, "c_5at_g.bin"),
    ] + [(a + k, 0x800, crc, n) for a, crc, n in (
            (0x8000, 0x15e9c5e9, "v_3pt.bin"), (0x9000, 0x12c8c95d, "v_5h_b.bin"),
            (0xa000, 0x59f8054d, "l_4m_b.bin"), (0xb000, 0x672e4714, "l_4n_b.bin"),
            (0xc000, 0xfeaa59ee, "l_4r_b.bin"), (0xd000, 0x20f2ef7e, "l_4s_b.bin"))
         for k in (0, 0x800)] + [
        (0xe000, 0x800, 0x45a4ed06, "s_3i_b.bin"),
        (0xe800, 0x800, 0x4743fe92, "s_3j_b.bin"),
        (0xf000, 0x100, 0xe273ede5, "c-2k.bpr"),
        (0xf100, 0x100, 0xe273ede5, "c-2k.bpr"),
        (0xf200, 0x100, 0xd6412358, "c-2j.bpr"),
        (0xf300, 0x100, 0xd6412358, "c-2j.bpr"),
        (0xf400, 0x100, 0xb869b8f5, "v-5e.bpr"),
    ]),
}


def build(name, romdir, samples):
    number, zipname, chips = GAMES[name]
    path = romdir / zipname
    if not path.is_file():
        return None, f"{zipname} not found"
    with zipfile.ZipFile(path) as archive:
        by_crc = {info.CRC: info for info in archive.infolist()}
        image = bytearray(b"\xff" * SIZES[number])
        if number == 3:
            image[0xf500:0x10000] = bytes(0x10000 - 0xf500)
            sound = samples.read_bytes() if samples else b"\x80" * SAMPLES
            if len(sound) != SAMPLES:
                return None, f"{samples}: {len(sound)} bytes, expected {SAMPLES}"
            image[SAMPLES_AT:SAMPLES_AT + SAMPLES] = sound
        missing = []
        for address, length, crc, chip in chips:
            info = by_crc.get(crc)
            if info is None:
                missing.append(f"{chip} (CRC {crc:08x})")
                continue
            data = archive.read(info)
            if len(data) != length or zlib.crc32(data) != crc:
                return None, f"{chip}: wrong size or damaged"
            image[address:address + length] = data
    if missing:
        return None, "missing in " + zipname + ": " + ", ".join(missing)
    header = b"ARC1" + bytes([number]) + bytes(11)
    return header + bytes(image), None


def main():
    args = sys.argv[1:]
    samples = None
    if "--samples" in args:
        i = args.index("--samples")
        samples = pathlib.Path(args[i + 1])
        del args[i:i + 2]
    if len(args) < 2 or any(n not in GAMES for n in args[2:]):
        sys.exit(__doc__)
    romdir, outdir = pathlib.Path(args[0]), pathlib.Path(args[1])
    outdir.mkdir(parents=True, exist_ok=True)
    failed = False
    for name in args[2:] or GAMES:
        data, error = build(name, romdir, samples)
        if error:
            print(f"{name}: {error}")
            failed = True
            continue
        (outdir / (name + ".arc")).write_bytes(data)
        print(f"{outdir / (name + '.arc')}: {len(data)} bytes")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
