#!/usr/bin/env python3
"""The picture shown until a cartridge is loaded: 256x240 NES palette indexes,
one per line in binary, for $readmemb in nes2hdmi.sv. Lines 8..231 are visible.

Font: the public domain "font8x8" shapes, bit 0 leftmost.

Usage: make_background.py out.txt
"""
import sys

FONT = {
    ' ': "0000000000000000", '-': "0000003f00000000", '.': "00000000000c0c00",
    ':': "000c0c00000c0c00", '+': "000c0c3f0c0c0000", '/': "6030180c06030100",
    '0': "3e63737b6f673e00", '1': "0c0e0c0c0c0c3f00", '2': "1e33301c06333f00",
    '3': "1e33301c30331e00", '4': "383c36337f307800", '5': "3f031f3030331e00",
    '6': "1c06031f33331e00", '7': "3f3330180c0c0c00", '8': "1e33331e33331e00",
    '9': "1e33333e30180e00",
    'A': "0c1e33333f333300", 'B': "3f66663e66663f00", 'C': "3c66030303663c00",
    'D': "1f36666666361f00", 'E': "7f46161e16467f00", 'F': "7f46161e16060f00",
    'G': "3c66030373667c00", 'H': "3333333f33333300", 'I': "1e0c0c0c0c0c1e00",
    'J': "7830303033331e00", 'K': "6766361e36666700", 'L': "0f06060646667f00",
    'M': "63777f7f6b636300", 'N': "63676f7b73636300", 'O': "1c36636363361c00",
    'P': "3f66663e06060f00", 'Q': "1e3333333b1e3800", 'R': "3f66663e36666700",
    'S': "1e33070e38331e00", 'T': "3f2d0c0c0c0c1e00", 'U': "3333333333333f00",
    'V': "33333333331e0c00", 'W': "6363636b7f776300", 'X': "6363361c1c366300",
    'Y': "3333331e0c0c1e00", 'Z': "7f6331184c667f00",
}
BACK, WHITE, BLUE, GREY, RED = 0x0f, 0x30, 0x12, 0x00, 0x16

picture = [BACK] * (256 * 240)


def text(line, string, colour, scale=1):
    y = 8 + line
    x = (256 - 8 * scale * len(string)) // 2
    for char in string.upper():
        rows = bytes.fromhex(FONT[char])
        for dy in range(8 * scale):
            for dx in range(8 * scale):
                if rows[dy // scale] >> (dx // scale) & 1:
                    picture[(y + dy) * 256 + x + dx] = colour
        x += 8 * scale


for bar, colour in enumerate([0x16, 0x27, 0x28, 0x1a, 0x12, 0x14]):
    for y in range(8 + 30 + bar * 3, 8 + 33 + bar * 3):
        for x in range(48, 208):
            picture[y * 256 + x] = colour

text(60, "NES", WHITE, 4)
text(104, "FOR THE FPGA COMPANION", GREY)
text(136, "F12 OR SELECT+START", WHITE)
text(150, "CHOOSE A CARTRIDGE", WHITE)
text(182, "BORDER: BLUE LOADING", BLUE)
text(194, "RED LOAD FAILED  ", RED)
text(206, "GREEN WRITING SAVE", 0x1a)

with open(sys.argv[1], "w") as f:
    f.write("".join(f"{p:06b}\n" for p in picture))
