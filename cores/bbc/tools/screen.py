#!/usr/bin/env python3
"""Draws the screen from the memory dump sim/tb_beeb.v writes: teletext (mode 7)
as text, the bitmap modes as a PNG. Knows the 6845 start address and sizes, the
video ULA's pixel packing and palette; no flashing, cursor or NuLA.

    screen.py dump [picture.png]"""
import struct
import sys
import zlib


def read(path):
    lines = open(path).read().split("\n")
    crtc = [int(v, 16) for v in lines[0].split()[1:]]
    ula = int(lines[1].split()[1], 16)
    palette = [int(v, 16) for v in lines[2].split()[1:]]
    ic32 = int(lines[3].split()[1], 16)
    start = lines.index("ram") + 1
    ram = bytes(int(v, 16) if "x" not in v else 0 for v in lines[start:start + 32768])
    return crtc, ula, palette, ic32, ram


def teletext(crtc, ram):
    start = (crtc[12] << 8 | crtc[13]) & 0x3ff
    columns, rows = crtc[1], crtc[6]
    out = []
    for y in range(rows):
        row = ""
        for x in range(columns):
            c = ram[0x7c00 | ((start + y * columns + x) & 0x3ff)] & 0x7f
            row += chr(c) if 32 <= c < 127 else " "
        out.append(row.rstrip())
    return "\n".join(out)


def png(path, width, height, rows):
    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))
    raw = b"".join(b"\0" + bytes(r) for r in rows)
    open(path, "wb").write(
        b"\x89PNG\r\n\x1a\n" +
        chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) +
        chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def bitmap(crtc, ula, palette, ic32, ram, path):
    columns, rows, lines = crtc[1], crtc[6], (crtc[9] & 31) + 1
    start = ((crtc[12] << 8 | crtc[13]) << 3) & 0xffff
    line_pixels = {3: 640, 2: 320, 1: 160, 0: 80}[(ula >> 2) & 3]
    if columns == 0 or rows == 0:
        sys.exit("the screen controller is not set up")
    # pixels a byte, from the standard screen width of that clock rate
    per_byte = max(1, line_pixels // (80 if ula & 0x10 else 40))
    # where the display wraps back to when it runs past &8000
    size = {0: 0x4000, 1: 0x2000, 2: 0x5000, 3: 0x2800}[(ic32 >> 4) & 3]
    scale = max(1, 640 // (columns * per_byte)) if columns * per_byte else 1
    width = columns * per_byte * scale
    picture = []
    for y in range(rows):
        for line in range(min(lines, 10)):
            row = bytearray()
            for x in range(columns):
                at = start + ((y * columns + x) << 3)
                if at >= 0x8000:
                    at -= size
                byte = ram[(at + line) & 0x7fff] if line < 8 else 0
                for p in range(per_byte):
                    s = ((byte << p) | ((1 << p) - 1)) & 0xff
                    logical = ((s >> 7) & 1) << 3 | ((s >> 5) & 1) << 2 | \
                              ((s >> 3) & 1) << 1 | ((s >> 1) & 1)
                    colour = (palette[logical] ^ 7) & 7
                    rgb = bytes([255 * (colour & 1), 255 * ((colour >> 1) & 1),
                                 255 * ((colour >> 2) & 1)])
                    row += rgb * scale
            picture += [row, row]
    png(path, width, len(picture), picture)
    print(f"{width // scale} x {len(picture) // 2} picture, start &{start:04X} -> {path}")


def main():
    crtc, ula, palette, ic32, ram = read(sys.argv[1])
    if ula & 2:
        print(teletext(crtc, ram))
    else:
        print(f"bitmap mode: ULA &{ula:02X}, {crtc[1]} x {crtc[6]} characters")
        if len(sys.argv) > 2:
            bitmap(crtc, ula, palette, ic32, ram, sys.argv[2])


if __name__ == "__main__":
    main()
