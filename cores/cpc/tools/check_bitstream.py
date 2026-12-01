#!/usr/bin/env python3
"""Fails unless the bitstream's block RAM section holds the OSD menu: Gowin only
warns when a memory file is missing, and the core would then have no menu. A few
other memories have preset contents too (about 1000 set bits), so the section
must hold at least as many set bits as the menu, which has far more than those.
(Method: loader/tools/check_bitstream.py.)
check_bitstream.py TangCPC.bin cpc_xml.hex"""
import re
import sys

stream = open(sys.argv[1], "rb").read()
menu = bytes(int(line, 16) for line in open(sys.argv[2]).read().split())


def bits(data):
    return sum(bin(byte).count("1") for byte in data)


# After the logic frames come the block RAM frames, 430 bytes each: six 0xff,
# the data, a two byte checksum. Find the first, then step through.
SYNC, FRAME = b"\xff" * 6, 430
start = next((m.start() for m in re.finditer(SYNC, stream)
              if m.start() > 577000 and stream[m.start() + FRAME:m.start() + FRAME + 6] == SYNC), None)
if start is None:
    sys.exit("no block RAM section found in the bitstream")
found = sum(bits(stream[at + 6:at + FRAME - 2])
            for at in range(start, len(stream) - FRAME, FRAME)
            if stream[at:at + 6] == SYNC and stream[at + FRAME:at + FRAME + 6] == SYNC)
wanted = bits(menu)
if found < wanted:
    sys.exit(f"bitstream block RAM holds {found} set bits, the menu alone has {wanted}: menu missing")
print(f"the menu is in the bitstream (block RAM: {found} set bits, menu: {wanted})")
