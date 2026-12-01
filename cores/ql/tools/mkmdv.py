#!/usr/bin/env python3
"""mkmdv.py OUT.mdv NAME [FILE[=QLNAME]]...

Makes a QL Microdrive cartridge image (QLAY layout, 255 sectors of 686 bytes,
174930 bytes) holding the given files.

The layout follows tools/nanoql_drive.py of NanoQL v0.3.9 (pR-0000,
GPL-3.0), rewritten shorter for this project. SPDX-License-Identifier:
GPL-3.0-only"""
import struct
import sys
import zlib

SECTORS, DATA, HEADER = 255, 512, 64
FREE, DAMAGED, MAP = 0xFD, 0xFF, 0xF8


def checksum(data):
    return ((0x0F0F + sum(data)) & 0xFFFF).to_bytes(2, "little")


def file_header(name, length):
    head = bytearray(HEADER)
    struct.pack_into(">I", head, 0, length)
    struct.pack_into(">H", head, 14, len(name))
    head[16:16 + len(name)] = name
    return bytes(head)


def record(number, name, ident, file, block, data):
    """One sector as the QLAY layout stores it."""
    sector = bytes((0xFF, number)) + name + ident.to_bytes(2, "big")
    pair = bytes((file, block))
    tail = bytes((0xAA, 0x55)) * 42 + (0x3B19).to_bytes(2, "little")
    mark = b"\xff\xff"
    return (bytes(10) + mark + sector + checksum(sector) +
            bytes(10) + mark + pair + checksum(pair) +
            bytes(6) + mark + data + checksum(data) + tail + b"Z" * 34)


def build(medium, files):
    """files: list of (QL name as bytes, contents)"""
    medium = medium.encode("ascii")[:10].ljust(10, b" ")
    ident = zlib.crc32(medium + b"".join(n + d for n, d in files)) & 0xFFFF
    blank = bytes((0xAA, 0x55)) * (DATA // 2)
    sectors = [[FREE, 0, blank] for _ in range(SECTORS)]
    mapping = [(FREE, 0)] * SECTORS
    mapping[0] = (MAP, 0)
    mapping[254] = (DAMAGED, 0)

    heads = [file_header(n, len(d) + HEADER) for n, d in files]
    directory = file_header(b"", (len(files) + 1) * HEADER) + b"".join(heads)
    streams = [directory] + [h + d for h, (_, d) in zip(heads, files)]

    def free_from(start):
        for step in range(SECTORS):
            at = (start - step) % SECTORS
            if mapping[at][0] == FREE:
                return at
        raise SystemExit("the files do not fit on one cartridge")

    current = 245
    for number, stream in enumerate(streams):
        for block in range((len(stream) + DATA - 1) // DATA):
            at = free_from(current)
            data = stream[block * DATA:(block + 1) * DATA].ljust(DATA, b"\0")
            sectors[at] = [number, block, data]
            mapping[at] = (number, block)
            # a gap of 13 sectors, as the QL writes them
            current = free_from((at - 13) % SECTORS)

    table = bytearray(DATA)
    for at, (file, block) in enumerate(mapping):
        table[at * 2:at * 2 + 2] = bytes((file, block))
    table[510] = 1
    table[511] = current
    sectors[0] = [0x80, 0, bytes(table)]

    order = [0] + list(range(254, 0, -1))
    image = b"".join(record(n, medium, ident, *sectors[n]) for n in order)
    assert len(image) == 174930
    return image


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    files = []
    for spec in sys.argv[3:]:
        path, _, name = spec.partition("=")
        name = name or path.rsplit("/", 1)[-1].replace(".", "_")
        files.append((name.encode("ascii"), open(path, "rb").read()))
    with open(sys.argv[1], "wb") as out:
        out.write(build(sys.argv[2], files))
    print(sys.argv[1] + ": " + (", ".join(n.decode() for n, _ in files) or "empty"))


if __name__ == "__main__":
    main()
