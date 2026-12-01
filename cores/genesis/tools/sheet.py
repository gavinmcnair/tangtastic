#!/usr/bin/env python3
"""(copied from this project's sms/tools)
sheet.py out.png columns in1.ppm in2.ppm ... : puts simulated pictures side
by side (left to right, top to bottom) for looking at."""
import struct
import sys
import zlib


def read(path):
    data = open(path, "rb").read().split(b"\n", 3)
    width, height = map(int, data[1].split())
    return width, height, data[3]


out, columns = sys.argv[1], int(sys.argv[2])
shots = [read(p) for p in sys.argv[3:]]
cell_w = max(s[0] for s in shots)
cell_h = max(s[1] for s in shots)
gap = 4
rows = (len(shots) + columns - 1) // columns
width = columns * (cell_w + gap) - gap
height = rows * (cell_h + gap) - gap
canvas = bytearray([128]) * (width * height * 3)
for n, (w, h, pixels) in enumerate(shots):
    left = (n % columns) * (cell_w + gap)
    top = (n // columns) * (cell_h + gap)
    for y in range(h):
        at = ((top + y) * width + left) * 3
        canvas[at:at + w * 3] = pixels[y * w * 3:(y + 1) * w * 3]
raw = b"".join(b"\0" + bytes(canvas[y * width * 3:(y + 1) * width * 3])
               for y in range(height))


def chunk(kind, body):
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))


open(out, "wb").write(
    b"\x89PNG\r\n\x1a\n"
    + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
print(f"{out}: {width}x{height}")
