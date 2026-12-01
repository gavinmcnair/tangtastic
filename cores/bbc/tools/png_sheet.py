#!/usr/bin/env python3
"""png_sheet.py out.png columns shrink files...: pictures (PNG from MAME, PPM
from the bench) side by side in one PNG, each shrunk by a whole factor."""
import struct
import sys
import zlib


def read_png(d):
    i, idat = 8, b""
    while i < len(d):
        n = struct.unpack(">I", d[i:i + 4])[0]
        t, c = d[i + 4:i + 8], d[i + 8:i + 8 + n]
        i += 12 + n
        if t == b"IHDR":
            w, h, _, ct = struct.unpack(">IIBB", c[:10])
        if t == b"IDAT":
            idat += c
    raw, bpp = zlib.decompress(idat), {2: 3, 6: 4}[ct]
    stride = w * bpp
    prev, rows, j = bytearray(stride), [], 0
    for _ in range(h):
        f, line = raw[j], bytearray(raw[j + 1:j + 1 + stride])
        j += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0
            b = prev[x]
            c = prev[x - bpp] if x >= bpp else 0
            if f == 1:
                line[x] = (line[x] + a) & 255
            elif f == 2:
                line[x] = (line[x] + b) & 255
            elif f == 3:
                line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(line)
        prev = line
    return w, h, bpp, rows


def read_ppm(d):
    magic, w, h, _, body = d.split(maxsplit=4)
    assert magic == b"P6"
    w, h = int(w), int(h)
    body = d[len(d) - w * h * 3:]
    return w, h, 3, [body[y * w * 3:(y + 1) * w * 3] for y in range(h)]


def write_png(path, w, h, rows):
    def chunk(t, c):
        return struct.pack(">I", len(c)) + t + c + struct.pack(">I", zlib.crc32(t + c))
    raw = b"".join(b"\0" + bytes(r) for r in rows)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


out, cols, shrink = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
images = []
for p in sys.argv[4:]:
    d = open(p, "rb").read()
    images.append(read_ppm(d) if d[:2] == b"P6" else read_png(d))
w = max(i[0] for i in images) // shrink
h = max(i[1] for i in images) // shrink
lines = (len(images) + cols - 1) // cols
canvas = [bytearray([80]) * ((w + 4) * cols * 3) for _ in range((h + 4) * lines)]
for k, (iw, ih, bpp, rows) in enumerate(images):
    ox, oy = (k % cols) * (w + 4), (k // cols) * (h + 4)
    for y in range(min(h, ih // shrink)):
        src = rows[y * shrink]
        for x in range(min(w, iw // shrink)):
            canvas[oy + y][(ox + x) * 3:(ox + x) * 3 + 3] = src[x * shrink * bpp:x * shrink * bpp + 3]
write_png(out, (w + 4) * cols, (h + 4) * lines, canvas)
