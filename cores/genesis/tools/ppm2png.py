#!/usr/bin/env python3
"""in.ppm out.png, for looking at simulated pictures."""
import struct
import sys
import zlib

data = open(sys.argv[1], "rb").read().split(b"\n", 3)
width, height = map(int, data[1].split())
pixels = data[3]
raw = b"".join(b"\0" + pixels[y * width * 3:(y + 1) * width * 3] for y in range(height))


def chunk(kind, body):
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))


open(sys.argv[2], "wb").write(
    b"\x89PNG\r\n\x1a\n"
    + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
