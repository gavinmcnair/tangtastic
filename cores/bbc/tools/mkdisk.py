#!/usr/bin/env python3
"""Acorn DFS disc images (.ssd, .dsd) for the BBC core: make, pad, list.

The core can only write inside a mounted file (the Companion cannot make it
longer), and many .ssd files are cut off after the last used sector. Pad them
to full size before putting them on the server or the card:

    mkdisk.py pad game.ssd [...]                 pads in place
    mkdisk.py blank save.ssd --title SAVES       an empty formatted disc
    mkdisk.py blank save.dsd --title SAVES       two sides
    mkdisk.py new out.ssd --title T --boot exec  '!BOOT=boot.txt' PROG=prog.bin,1900,8023
    mkdisk.py list game.ssd

File data for "new": NAME=path[,load[,exec]], addresses in hex; a name may have
a directory, as in B.PROG. Text for !BOOT needs carriage returns: newlines in
a file named !BOOT are converted.
"""
import argparse
import pathlib
import sys

SECTOR = 256
TRACK = 10 * SECTOR
SSD_SIZE = 80 * TRACK               # 204,800
DSD_SIZE = 2 * SSD_SIZE
BOOT = {"none": 0, "load": 1, "run": 2, "exec": 3}


def catalogue(title, files, sectors, boot):
    """files: (directory, name, load, exec, length, start sector)"""
    cat = bytearray(2 * SECTOR)
    name = title.encode("ascii")[:12].ljust(12, b"\0")
    cat[0:8] = name[:8]
    cat[SECTOR:SECTOR + 4] = name[8:]
    cat[SECTOR + 5] = len(files) * 8
    cat[SECTOR + 6] = (boot << 4) | (sectors >> 8)
    cat[SECTOR + 7] = sectors & 0xff
    # DFS lists files with the highest start sector first
    for i, (directory, fname, load, execute, length, start) in enumerate(
            sorted(files, key=lambda f: -f[5])):
        at = 8 + 8 * i
        cat[at:at + 7] = fname.encode("ascii").ljust(7)[:7]
        cat[at + 7] = ord(directory)
        m = SECTOR + at
        cat[m:m + 2] = (load & 0xffff).to_bytes(2, "little")
        cat[m + 2:m + 4] = (execute & 0xffff).to_bytes(2, "little")
        cat[m + 4:m + 6] = (length & 0xffff).to_bytes(2, "little")
        cat[m + 6] = (((execute >> 16) & 3) << 6 | ((length >> 16) & 3) << 4 |
                      ((load >> 16) & 3) << 2 | ((start >> 8) & 3))
        cat[m + 7] = start & 0xff
    return cat


def side(title, files, boot=0, sectors=800):
    """one side: files is a list of (name, data, load, exec)"""
    if len(files) > 31:
        sys.exit("a DFS catalogue holds 31 files")
    image = bytearray(sectors * SECTOR)
    entries, start = [], 2
    for name, data, load, execute in files:
        directory, fname = (name[0], name[2:]) if name[1:2] == "." else ("$", name)
        if not 1 <= len(fname) <= 7:
            sys.exit(f"bad DFS file name {name!r}")
        used = (len(data) + SECTOR - 1) // SECTOR
        if start + used > sectors:
            sys.exit("the files do not fit on the disc")
        image[start * SECTOR:start * SECTOR + len(data)] = data
        entries.append((directory, fname, load, execute, len(data), start))
        start += used
    image[:2 * SECTOR] = catalogue(title, entries, sectors, boot)
    return bytes(image)


def interleave(side0, side1):
    """a .dsd: a track of side 0, a track of side 1, and so on"""
    out = bytearray()
    for at in range(0, len(side0), TRACK):
        out += side0[at:at + TRACK] + side1[at:at + TRACK]
    return bytes(out)


def listing(image):
    cat = image[:2 * SECTOR]
    title = (cat[0:8] + cat[256:260]).rstrip(b"\0 ").decode("latin1")
    count = cat[261] // 8
    sectors = (cat[262] & 3) << 8 | cat[263]
    boot = (cat[262] >> 4) & 3
    lines = [f"title {title!r}, {sectors} sectors, boot option {boot}, {count} files"]
    for i in range(count):
        name = cat[8 + 8 * i:16 + 8 * i]
        m = cat[264 + 8 * i:272 + 8 * i]
        load = m[0] | m[1] << 8 | ((m[6] >> 2) & 3) << 16
        execute = m[2] | m[3] << 8 | ((m[6] >> 6) & 3) << 16
        length = m[4] | m[5] << 8 | ((m[6] >> 4) & 3) << 16
        start = m[7] | (m[6] & 3) << 8
        text = chr(name[7] & 0x7f) + "." + bytes(c & 0x7f for c in name[:7]).decode("latin1")
        lines.append(f"  {text}  load {load:05X} exec {execute:05X} "
                     f"length {length:05X} sector {start:3d}")
    return "\n".join(lines)


def full_size(path):
    if path.suffix.lower() == ".dsd":
        return DSD_SIZE
    if path.suffix.lower() == ".ssd":
        return SSD_SIZE
    sys.exit(f"{path}: not .ssd or .dsd")


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("pad", help="pad images to 200 KB (.ssd) or 400 KB (.dsd)")
    p.add_argument("images", nargs="+", type=pathlib.Path)
    p = sub.add_parser("blank", help="make an empty formatted image")
    p.add_argument("image", type=pathlib.Path)
    p.add_argument("--title", default="BLANK")
    p = sub.add_parser("new", help="make a one sided image from files")
    p.add_argument("image", type=pathlib.Path)
    p.add_argument("--title", default="DISC")
    p.add_argument("--boot", choices=BOOT, default="none")
    p.add_argument("files", nargs="*")
    p = sub.add_parser("list", help="show a catalogue")
    p.add_argument("image", type=pathlib.Path)
    args = parser.parse_args()

    if args.command == "pad":
        for path in args.images:
            data, want = path.read_bytes(), full_size(path)
            if len(data) > want:
                sys.exit(f"{path}: {len(data)} bytes, more than {want}")
            if len(data) < want:
                path.write_bytes(data.ljust(want, b"\0"))
                print(f"{path}: {len(data)} -> {want} bytes")
            else:
                print(f"{path}: already full size")
    elif args.command == "blank":
        one = side(args.title, [])
        data = interleave(one, one) if full_size(args.image) == DSD_SIZE else one
        args.image.write_bytes(data)
    elif args.command == "new":
        files = []
        for item in args.files:
            name, _, rest = item.partition("=")
            parts = rest.split(",")
            data = pathlib.Path(parts[0]).read_bytes()
            if name.upper().endswith("!BOOT"):
                data = data.replace(b"\r\n", b"\r").replace(b"\n", b"\r")
            load = int(parts[1], 16) if len(parts) > 1 else 0
            execute = int(parts[2], 16) if len(parts) > 2 else load
            files.append((name, data, load, execute))
        args.image.write_bytes(side(args.title, files, BOOT[args.boot]))
    else:
        print(listing(args.image.read_bytes()))


if __name__ == "__main__":
    main()
