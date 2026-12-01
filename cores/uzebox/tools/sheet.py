#!/usr/bin/env python3
"""sheet.py OUT.png COLUMNS FILE.ppm...   puts screenshots (all the same size)
at half size side by side, in the order given."""
import struct
import sys
import zlib

out, cols, files = sys.argv[1], int(sys.argv[2]), sys.argv[3:]


def load(name):
    with open(name, "rb") as f:
        assert f.readline().strip() == b"P6"
        w, h = map(int, f.readline().split())
        f.readline()
        pix = f.read(w * h * 3)
    half = [b"".join(pix[(y * w + x) * 3:(y * w + x) * 3 + 3] for x in range(0, w, 2))
            for y in range(0, h, 2)]
    return w // 2, h // 2, half


tiles = [load(f) for f in files]
w, h = tiles[0][0], tiles[0][1]
rows = (len(tiles) + cols - 1) // cols
gap = b"\xff\x00\xff" * 4
lines = []
for r in range(rows):
    for y in range(h):
        row = [tiles[r * cols + c][2][y] if r * cols + c < len(tiles) else bytes(w * 3)
               for c in range(cols)]
        lines.append(gap.join(row))
    width = len(lines[-1]) // 3
    lines += [b"\xff\x00\xff" * width] * 4
W, H = len(lines[0]) // 3, len(lines)


def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))


raw = b"".join(b"\0" + line for line in lines)
with open(out, "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
print(out, W, H)
