#!/usr/bin/env python3
"""ppm2png.py [--scale N] [--sheet out.png] in.ppm|in.hex ...

Converts the pictures the simulations write (the framebuffer words of
sim/tb_game.v, or binary PPM) to PNG; --sheet puts them side by side in
one image, four across, in the order given.
"""
import struct
import sys
import zlib


def read(path):
    data = open(path, "rb").read()
    if data.startswith(b"P6"):
        parts = data.split(b"\n", 3)
        w, h = map(int, parts[1].split())
        return w, h, parts[3]
    lines = data.split()
    gbc = int(lines[0])
    grey = (0xF8, 0xA8, 0x58, 0x10)
    out = bytearray()
    for word in lines[1:]:
        value = int(word.replace(b"x", b"0"), 16)
        for p in (value & 0x7FFF, (value >> 16) & 0x7FFF):
            if gbc:
                out += bytes(((p >> s) & 31) * 255 // 31 for s in (0, 5, 10))
            else:
                out += bytes((grey[p & 3],) * 3)
    return 160, 144, bytes(out)


def write(path, w, h, rgb):
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    rows = b"".join(b"\0" + rgb[y * w * 3:(y + 1) * w * 3] for y in range(h))
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n"
                           + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                           + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def scale(w, h, rgb, n):
    out = bytearray()
    for y in range(h):
        row = b"".join(rgb[(y * w + x) * 3:(y * w + x) * 3 + 3] * n for x in range(w))
        out += row * n
    return w * n, h * n, bytes(out)


def main():
    args = sys.argv[1:]
    n, sheet = 1, None
    while args and args[0].startswith("--"):
        if args[0] == "--scale":
            n = int(args[1])
        elif args[0] == "--sheet":
            sheet = args[1]
        else:
            sys.exit(__doc__)
        args = args[2:]
    pictures = [scale(*read(p), n) for p in args]
    if not sheet:
        for path, (w, h, rgb) in zip(args, pictures):
            write(path.rsplit(".", 1)[0] + ".png", w, h, rgb)
        return
    w, h = pictures[0][0], pictures[0][1]
    across = min(4, len(pictures))
    down = (len(pictures) + across - 1) // across
    gap = 4
    W, H = across * (w + gap) - gap, down * (h + gap) - gap
    canvas = bytearray((200, 30, 30) * (W * H))
    for i, (_, _, rgb) in enumerate(pictures):
        ox, oy = (i % across) * (w + gap), (i // across) * (h + gap)
        for y in range(h):
            at = ((oy + y) * W + ox) * 3
            canvas[at:at + w * 3] = rgb[y * w * 3:(y + 1) * w * 3]
    write(sheet, W, H, bytes(canvas))
    print("%s: %d pictures, %dx%d" % (sheet, len(pictures), W, H))


main()
