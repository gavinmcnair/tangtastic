#!/usr/bin/env python3
"""cart_guess.py file...: the mapper rtl/cart_loader.v guesses for a cartridge file with the
menu on "Auto": the same rule, kept in step by hand. Written for this project."""
import sys
NAMES = {1: "konami", 2: "konami_scc", 3: "ascii8", 4: "ascii16", 5: "superloderunner", 6: "nomapper"}


def guess(d):
    banks = (len(d) + 8191) // 8192
    if not d[:2] == b"AB" or len(d) > 2 << 20:
        return None
    if banks <= 4:
        return 6
    if d[2:4] == b"\0\0" and d[9] & 0xC0 == 0x80 and banks == 16:
        return 5
    # the loader counts over whole sectors: bytes after the end of the file are whatever is on
    # the card, taken as zero here
    d = d + b"\0" * (-len(d) % 512)
    a8 = scc = kon = 0
    low = False
    for i in range(len(d) - 2):
        if d[i] != 0x32:
            continue
        lo, hi = d[i + 1], d[i + 2]
        if lo == 0:
            a8 += hi in (0x68, 0x78)
            scc += hi in (0x50, 0x90, 0xB0)
            kon += hi in (0x40, 0x80, 0xA0)
            low |= hi in (0x60, 0x70)
        if lo == 0xFF and hi == 0x77:
            low = True
    return 3 if a8 >= 2 else 2 if scc >= 3 else 1 if kon >= 2 else 4 if low else 3


if __name__ == "__main__":
    for f in sys.argv[1:]:
        k = guess(open(f, "rb").read())
        print(f"{NAMES.get(k, 'not a cartridge'):16} {f}")
