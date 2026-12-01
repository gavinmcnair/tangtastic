#!/usr/bin/env python3
"""mkfat.py OUT.img FILE[=NAME]...

Makes a FAT16 SD card image (no partition table) holding the given files in
its root folder, for Uzebox games that read data from the card. Names must be
8.3; they are stored in capitals. The image is 4 MB or more, padded to whole
megabytes. The output depends only on the files' names and contents."""
import pathlib
import struct
import sys

SECTOR = 512


def short_name(name):
    base, _, ext = name.upper().rpartition(".") if "." in name else (name.upper(), "", "")
    ok = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!#$%&'()-@^_`{}~")
    if not (0 < len(base) <= 8 and len(ext) <= 3 and set(base) <= ok and set(ext) <= ok):
        raise SystemExit(f"not an 8.3 name: {name}")
    return base.ljust(8).encode() + ext.ljust(3).encode()


def build(files):
    spc = 1                                    # sectors per cluster
    need = sum(len(d) for _, d in files)
    total = max(4 * 2048, (need * 5 // 4 // SECTOR + 2 * 2048))
    total = (total + 2047) // 2048 * 2048
    while total // spc > 60000:
        spc *= 2
    reserved, nfats, root_entries = 1, 2, 512
    root_sectors = root_entries * 32 // SECTOR
    fat_sectors = ((total // spc + 2) * 2 + SECTOR - 1) // SECTOR
    data_start = reserved + nfats * fat_sectors + root_sectors
    clusters = (total - data_start) // spc
    assert 4085 <= clusters < 65525, clusters
    img = bytearray(total * SECTOR)
    boot = bytearray(SECTOR)
    boot[0:3] = b"\xeb\x3c\x90"
    boot[3:11] = b"MSDOS5.0"
    struct.pack_into("<HBHBHHBHHHII", boot, 11, SECTOR, spc, reserved, nfats,
                     root_entries, total if total < 65536 else 0, 0xF8,
                     fat_sectors, 63, 255, 0, total if total >= 65536 else 0)
    boot[36], boot[38] = 0x80, 0x29
    boot[39:43] = struct.pack("<I", 0x555A4542)
    boot[43:54] = b"UZEBOX     "
    boot[54:62] = b"FAT16   "
    boot[510:512] = b"\x55\xaa"
    img[0:SECTOR] = boot
    fat = [0xFFF8, 0xFFFF]
    entries = bytearray()
    cluster = 2
    for name, data in files:
        n = (len(data) + spc * SECTOR - 1) // (spc * SECTOR)
        first = cluster if n else 0
        for k in range(n):
            fat.append(cluster + k + 1 if k < n - 1 else 0xFFFF)
        at = (data_start + (cluster - 2) * spc) * SECTOR
        img[at:at + len(data)] = data
        cluster += n
        e = bytearray(32)
        e[0:11] = short_name(name)
        e[11] = 0x20
        struct.pack_into("<H", e, 16, 0x5D7D)   # dates: 2026-11-29
        struct.pack_into("<H", e, 24, 0x5D7D)
        struct.pack_into("<H", e, 26, first)
        struct.pack_into("<I", e, 28, len(data))
        entries += e
    assert len(entries) <= root_entries * 32 and cluster - 2 <= clusters
    table = struct.pack(f"<{len(fat)}H", *fat)
    for i in range(nfats):
        at = (reserved + i * fat_sectors) * SECTOR
        img[at:at + len(table)] = table
    at = (reserved + nfats * fat_sectors) * SECTOR
    img[at:at + len(entries)] = entries
    return bytes(img)


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    files = []
    for arg in sys.argv[2:]:
        path, _, name = arg.partition("=")
        files.append((name or pathlib.Path(path).name, pathlib.Path(path).read_bytes()))
    names = [short_name(n) for n, _ in files]
    if len(set(names)) != len(names):
        raise SystemExit("two files with the same name")
    pathlib.Path(sys.argv[1]).write_bytes(build(files))


if __name__ == "__main__":
    main()
