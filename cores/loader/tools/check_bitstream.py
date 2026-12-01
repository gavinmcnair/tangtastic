#!/usr/bin/env python3
"""Fails unless the bitstream really contains the program, the font and the
configuration: Gowin only warns when a memory file is missing. The bits set in
the block RAM section must equal the bits set in those two files.
check_bitstream.py loader.bin gen/fw.bin gen/font.bin config.xml"""
import re
import sys

stream, *contents = [open(name, "rb").read() for name in sys.argv[1:]]


def bits(data):
    return sum(bin(byte).count("1") for byte in data)


# After the 577 KB of logic frames come the block RAM frames, 430 bytes each:
# six 0xff, the data, a two byte checksum. Find the first, then step through.
SYNC, FRAME = b"\xff" * 6, 430
start = next(m.start() for m in re.finditer(SYNC, stream)
             if m.start() > 577000 and stream[m.start() + FRAME:m.start() + FRAME + 6] == SYNC)
found = sum(bits(stream[at + 6:at + FRAME - 2])
            for at in range(start, len(stream) - FRAME, FRAME)
            if stream[at:at + 6] == SYNC and stream[at + FRAME:at + FRAME + 6] == SYNC)
wanted = sum(bits(data) for data in contents)
if found != wanted:
    sys.exit(f"bitstream block RAM holds {found} set bits, expected {wanted}: "
             "program, font or configuration missing")
print(f"program, font and configuration are in the bitstream ({found} bits)")
