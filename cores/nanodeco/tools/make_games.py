#!/usr/bin/env python3
"""Makes the game files of the Data East core from the user's own MAME sets.

    python3 -I tools/make_games.py ROMDIR [--out DIR] [--check]
                                   [--test-without-mcu]

ROMDIR holds karnov.zip, chelnov.zip and/or wndrplnt.zip. For each, the ROM
image is assembled as the MRA in upstream/tools/mra describes it (JTFRAME's
format: parts found by CRC, byte interleaving), compared with the MRA's MD5 and
written as "<Game>.deco": a 16 byte header (rtl/nd_loader.v) and the image.
A game with a missing or different file is not written.

--check             only report which files are present
--test-without-mcu  for simulation only: write the image even though the
                    microcontroller program is missing (filled with 0xFF), as
                    "<Game> NO-MCU TEST.deco". Such a game cannot be played.

Written for this project (upstream has its own tools/mra2rom.py, same rules).
Reads the zips, runs nothing from them."""
import argparse
import hashlib
import pathlib
import struct
import sys
import xml.etree.ElementTree as ET
import zipfile
import zlib

root = pathlib.Path(__file__).resolve().parent.parent
MRA = root / "upstream/tools/mra"
# set name: file name, MRA, header flags (bit 0 coins to slot B, bit 1
# difficulty in DIP bits 11:10)
GAMES = {
    "karnov": ("Karnov", "Karnov (US, rev 6).mra", 0),
    "chelnov": ("Chelnov", "Atomic Runner Chelnov (World).mra", 3),
    "wndrplnt": ("Wonder Planet", "Wonder Planet (Japan).mra", 2),
}
MCU_CRC = {"karnov": 0xD056DE4E, "chelnov": 0xB7045395, "wndrplnt": 0xB481F6A9}
PROM_START = 0x138000          # the microcontroller program is the first 4 KB


def hexbytes(text):
    return bytes(int(t, 16) for t in (text or "").split())


def parts_of(rom):
    seen = {}
    for p in rom.iter("part"):
        if p.get("crc"):
            seen.setdefault(int(p.get("crc"), 16), p.get("name"))
    return seen


def interleave(node, get):
    width = int(node.get("output")) // 8
    fingers = []
    for p in node.findall("part"):
        m = p.get("map")
        fingers.append([get(p), m, max(int(c) for c in m), 0])
    order = [next(f for f in fingers if f[1][j] != "0") for j in range(width)]
    out = bytearray()
    while True:
        for j in range(width - 1, -1, -1):     # rightmost map character first
            data, m, _, pos = order[j]
            out.append(data[pos + int(m[j]) - 1])
        done = False
        for f in fingers:
            f[3] += f[2]
            done = done or f[3] >= len(f[0])
        if done:
            return bytes(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("romdir", type=pathlib.Path)
    ap.add_argument("--out", type=pathlib.Path, default=root / "deploy/Data East/disk")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--test-without-mcu", action="store_true")
    args = ap.parse_args()
    failed = 0
    for setname, (title, mraname, flags) in GAMES.items():
        zpath = args.romdir / f"{setname}.zip"
        if not zpath.is_file():
            print(f"{setname}: no {zpath.name}")
            failed += 1
            continue
        mra = ET.parse(MRA / mraname).getroot()
        rom = next(r for r in mra.findall("rom") if r.get("index") == "0")
        zf = zipfile.ZipFile(zpath)
        have = {i.CRC: i for i in zf.infolist() if not i.is_dir()}
        wanted = parts_of(rom)
        missing = {c: n for c, n in wanted.items() if c not in have}
        for c, n in missing.items():
            print(f"{setname}: missing {n} (CRC32 {c:08x}"
                  f"{', the microcontroller program, 4096 bytes' if c == MCU_CRC[setname] else ''})")
        stub = args.test_without_mcu and set(missing) == {MCU_CRC[setname]}
        if args.check or (missing and not stub):
            if missing:
                failed += 1
                print(f"{setname}: not written")
            else:
                print(f"{setname}: all {len(wanted)} files present")
            continue

        def get(p):
            crc = int(p.get("crc"), 16)
            if crc not in have:
                data = b"\xff" * 4096
            else:
                data = zf.read(have[crc])
                if zlib.crc32(data) != crc:
                    sys.exit(f"{setname}: {p.get('name')} is damaged in the zip")
            off = int(p.get("offset", "0"), 0)
            ln = int(p.get("length", "0"), 0)
            return data[off:off + ln] if ln else data[off:]

        image = bytearray()
        for node in rom:
            if node.tag == "part":
                if node.get("crc"):
                    image += get(node)
                else:
                    image += hexbytes(node.text) * int(node.get("repeat", "1"), 0)
            elif node.tag == "interleave":
                image += interleave(node, get)
            else:
                sys.exit(f"{mraname}: <{node.tag}> is not handled")
        md5 = hashlib.md5(image).hexdigest()
        if not stub and md5 != rom.get("asm_md5"):
            print(f"{setname}: the image's MD5 {md5} is not the MRA's {rom.get('asm_md5')}: not written")
            failed += 1
            continue
        dips = [int(x, 16) for x in mra.find("switches").get("default").split(",")]
        core = next(r for r in mra.findall("rom") if r.get("index") == "1")
        volume = hexbytes(core.find("part").text)[1]
        header = (b"JTKN" + struct.pack(">I", len(image)) + bytes(dips[:2]) +
                  bytes([volume, flags]) + bytes(4))
        args.out.mkdir(parents=True, exist_ok=True)
        name = f"{title}{' NO-MCU TEST' if stub else ''}.deco"
        data = header + image
        (args.out / name).write_bytes(data)
        print(f"{setname}: {name}, {len(data)} bytes, image MD5 {md5}"
              f"{' (WITHOUT the microcontroller: not playable)' if stub else ' (matches the MRA)'}"
              f"\n    SHA-256 {hashlib.sha256(data).hexdigest()}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
