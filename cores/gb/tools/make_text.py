#!/usr/bin/env python3
"""make_text.py font8x8.hex out.hex

The status messages shown while no game runs, drawn with the public domain
8x8 font into one block RAM: 8 messages x 8 rows x 32 columns, one byte per
character row (bit 7 left). rtl/gb_video.sv reads it.
"""
import sys

MESSAGES = [
    "GAME BOY / GAME BOY COLOR",       # 0 title, always above the others
    "WAITING FOR FPGA COMPANION",      # 1
    "PRESS F12 AND PICK A CARTRIDGE",  # 2
    "LOADING ...",                     # 3
    "NOT A GAME BOY FILE",             # 4
    "CARTRIDGE FILE TOO LARGE",        # 5
    "HELD IN RESET BY COMPANION",      # 6
    "",                                # 7
]

font = [int(x, 16) for x in open(sys.argv[1]).read().split()]
assert len(font) == 1024
out = []
for text in MESSAGES:
    assert len(text) <= 32
    line = text.center(32)
    for row in range(8):
        out.extend(font[ord(c) * 8 + row] for c in line)
assert len(out) == 2048
open(sys.argv[2], "w").write("".join("%02x\n" % b for b in out))
print("%s: %d messages" % (sys.argv[2], len(MESSAGES)))
