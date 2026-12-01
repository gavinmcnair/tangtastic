#!/usr/bin/env python3
"""pgm2png.py in.pgm out.png [crop x0 y0 x1 y1]: binary PGM (P5) to PNG, no libraries."""
import sys, zlib, struct
d = open(sys.argv[1], 'rb').read()
parts = d.split(b'\n', 3)
w, h = map(int, parts[1].split()); px = parts[3]
x0, y0, x1, y1 = (map(int, sys.argv[3:7]) if len(sys.argv) >= 7 else (0, 0, w, h))
rows = b''.join(b'\0' + bytes(px[y*w+x0:y*w+x1]) for y in range(y0, y1))
def ch(t, b): c = struct.pack('>I', len(b)) + t + b; return c + struct.pack('>I', zlib.crc32(t + b))
open(sys.argv[2], 'wb').write(b'\x89PNG\r\n\x1a\n' + ch(b'IHDR', struct.pack('>IIBBBBB', x1-x0, y1-y0, 8, 0, 0, 0, 0)) + ch(b'IDAT', zlib.compress(rows)) + ch(b'IEND', b''))
