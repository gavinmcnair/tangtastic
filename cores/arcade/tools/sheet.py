#!/usr/bin/env python3
"""A contact sheet of pictures: sheet.py out.png columns in.ppm|in.png ...
Reads binary PPM and the 8 bit RGB(A) PNGs MAME writes."""
import struct
import sys
import zlib


def read_ppm(data):
    head = data.split(b"\n", 3)
    w, h = map(int, head[1].split())
    return w, h, head[3]


def read_png(data):
    pos, idat, w, h, kind, palette = 8, b"", 0, 0, 2, None
    while pos < len(data):
        n = struct.unpack(">I", data[pos:pos + 4])[0]
        tag, body = data[pos + 4:pos + 8], data[pos + 8:pos + 8 + n]
        if tag == b"IHDR":
            w, h, depth, kind = struct.unpack(">IIBB", body[:10])
            assert depth == 8 and kind in (2, 6, 3), (depth, kind)
        elif tag == b"PLTE":
            palette = body
        elif tag == b"IDAT":
            idat += body
        pos += 12 + n
    raw = zlib.decompress(idat)
    bpp = {2: 3, 6: 4, 3: 1}[kind]
    stride = w * bpp
    out, prev = bytearray(), bytearray(stride)
    p = 0
    for _ in range(h):
        f, line = raw[p], bytearray(raw[p + 1:p + 1 + stride])
        p += 1 + stride
        for i in range(stride):
            a = line[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            if f == 1:
                line[i] = (line[i] + a) & 255
            elif f == 2:
                line[i] = (line[i] + b) & 255
            elif f == 3:
                line[i] = (line[i] + (a + b) // 2) & 255
            elif f == 4:
                q = a + b - c
                pa, pb, pc = abs(q - a), abs(q - b), abs(q - c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        prev = line
        for x in range(w):
            if kind == 3:
                out += palette[3 * line[x]:3 * line[x] + 3]
            else:
                out += line[x * bpp:x * bpp + 3]
    return w, h, bytes(out)


def chunk(tag, body):
    return struct.pack(">I", len(body)) + tag + body + struct.pack(">I", zlib.crc32(tag + body))


def load(name):
    data = open(name, "rb").read()
    w, h, px = read_ppm(data) if data[:2] == b"P6" else read_png(data)
    if h >= 3 * w and h % 3 == 0:      # MAME's Galaxian screen: 3 samples a pixel
        px = b"".join(px[y * w * 3:(y + 1) * w * 3] for y in range(0, h, 3))
        h //= 3
    return w, h, px


def main():
    out, cols, names = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
    images = [load(name) for name in names]
    cw = max(i[0] for i in images) + 8
    ch = max(i[1] for i in images) + 8
    rows = (len(images) + cols - 1) // cols
    W, H = cw * cols, ch * rows
    canvas = bytearray(b"\x60" * (W * H * 3))
    for k, (w, h, px) in enumerate(images):
        ox, oy = (k % cols) * cw + 4, (k // cols) * ch + 4
        for y in range(h):
            at = ((oy + y) * W + ox) * 3
            canvas[at:at + w * 3] = px[y * w * 3:(y + 1) * w * 3]
    raw = b"".join(b"\0" + bytes(canvas[y * W * 3:(y + 1) * W * 3]) for y in range(H))
    open(out, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
                          + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))


if __name__ == "__main__":
    main()
