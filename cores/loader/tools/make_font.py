#!/usr/bin/env python3
"""gen/font.hex and gen/font.bin: 128 characters of 8x8, one byte per line,
bit 0 leftmost, the public domain "font8x8" shapes."""
import pathlib

root = pathlib.Path(__file__).resolve().parent.parent
# the font of the project's earlier Amiga menu (amiga/, removed 2026-11-25),
# itself the public domain "font8x8" shapes
LETTERS = {
    ' ': "0000000000000000",
    '0': "3e63737b6f673e00",
    '1': "0c0e0c0c0c0c3f00",
    '2': "1e33301c06333f00",
    '3': "1e33301c30331e00",
    '4': "383c36337f307800",
    '5': "3f031f3030331e00",
    '6': "1c06031f33331e00",
    '7': "3f3330180c0c0c00",
    '8': "1e33331e33331e00",
    '9': "1e33333e30180e00",
    'A': "0c1e33333f333300",
    'B': "3f66663e66663f00",
    'C': "3c66030303663c00",
    'D': "1f36666666361f00",
    'E': "7f46161e16467f00",
    'F': "7f46161e16060f00",
    'G': "3c66030373667c00",
    'H': "3333333f33333300",
    'I': "1e0c0c0c0c0c1e00",
    'J': "7830303033331e00",
    'K': "6766361e36666700",
    'L': "0f06060646667f00",
    'M': "63777f7f6b636300",
    'N': "63676f7b73636300",
    'O': "1c36636363361c00",
    'P': "3f66663e06060f00",
    'Q': "1e3333333b1e3800",
    'R': "3f66663e36666700",
    'S': "1e33070e38331e00",
    'T': "3f2d0c0c0c0c1e00",
    'U': "3333333333333f00",
    'V': "33333333331e0c00",
    'W': "6363636b7f776300",
    'X': "6363361c1c366300",
    'Y': "3333331e0c0c1e00",
    'Z': "7f6331184c667f00",
    '-': "0000003f00000000",
    # small letters: a Wi-Fi password's case has to be seen
    'a': "00001e303e336e00",
    'b': "0706063e66663b00",
    'c': "00001e3303331e00",
    'd': "3830303e33336e00",
    'e': "00001e333f031e00",
    'f': "1c36060f06060f00",
    'g': "00006e33333e301f",
    'h': "0706366e66666700",
    'i': "0c000e0c0c0c1e00",
    'j': "300030303033331e",
    'k': "070666361e366700",
    'l': "0e0c0c0c0c0c1e00",
    'm': "0000337f7f6b6300",
    'n': "00001f3333333300",
    'o': "00001e3333331e00",
    'p': "00003b66663e060f",
    'q': "00006e33333e3078",
    'r': "00003b6e66060f00",
    's': "00003e031e301f00",
    't': "080c3e0c0c2c1800",
    'u': "0000333333336e00",
    'v': "00003333331e0c00",
    'w': "0000636b7f7f3600",
    'x': "000063361c366300",
    'y': "00003333333e301f",
    'z': "00003f190c263f00",
}
glyphs = {char: bytes.fromhex(rows) for char, rows in LETTERS.items()}

PUNCTUATION = {
    "!": "183c3c1818001800", '"': "3636000000000000", "#": "36367f367f363600",
    "$": "0c3e031e301f0c00", "%": "006333180c666300", "&": "1c361c6e3b336e00",
    "'": "0606030000000000", "(": "180c0606060c1800", ")": "060c1818180c0600",
    "*": "00663cff3c660000", "+": "000c0c3f0c0c0000", ",": "00000000000c0c06",
    "-": "0000003f00000000", ".": "00000000000c0c00", "/": "6030180c06030100",
    ":": "000c0c00000c0c00", ";": "000c0c00000c0c06", "<": "180c0603060c1800",
    "=": "00003f00003f0000", ">": "060c1830180c0600", "?": "1e3330180c000c00",
    "@": "3e637b7b7b031e00", "[": "1e06060606061e00", "\\": "03060c1830604000",
    "]": "1e18181818181e00", "^": "081c366300000000", "_": "00000000000000ff",
    "`": "0c0c180000000000", "{": "380c0c070c0c3800", "|": "1818180018181800",
    "}": "070c0c380c0c0700", "~": "6e3b000000000000",
}
for char, rows in PUNCTUATION.items():
    glyphs.setdefault(char, bytes.fromhex(rows))

glyphs[chr(127)] = bytes.fromhex("3c7effffffff7e3c")   # a ball: the scroller's

font = bytearray(128 * 8)
# every character that can be typed has a shape of its own
assert all(chr(c) in glyphs for c in range(33, 128))
assert len({glyphs[chr(c)] for c in range(33, 127)}) == 94
for code in range(128):
    glyph = glyphs.get(chr(code))
    if glyph:
        font[code * 8:code * 8 + 8] = glyph
(root / "gen").mkdir(exist_ok=True)
(root / "gen" / "font.bin").write_bytes(font)
(root / "gen" / "font.hex").write_text("".join(f"{b:02x}\n" for b in font))
