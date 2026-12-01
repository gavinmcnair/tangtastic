#!/usr/bin/env python3
"""zoom.py out.png x y w h scale in...: the same piece of several pictures,
enlarged, side by side."""
import struct
import sys
import zlib

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from sheet import chunk, load


def main():
    out = sys.argv[1]
    x0, y0, w, h, k = map(int, sys.argv[2:7])
    parts = []
    for name in sys.argv[7:]:
        iw, ih, px = load(name)
        piece = []
        for y in range(y0, y0 + h):
            row = px[(y * iw + x0) * 3:(y * iw + x0 + w) * 3]
            wide = b"".join(row[i:i + 3] * k for i in range(0, len(row), 3))
            piece += [wide] * k
        parts.append(piece)
    W = len(parts) * (w * k + 8)
    raw = b"".join(b"\0" + b"".join(p[y] + b"\x60" * 24 for p in parts) for y in range(h * k))
    open(out, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, h * k, 8, 2, 0, 0, 0))
                          + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))


main()
