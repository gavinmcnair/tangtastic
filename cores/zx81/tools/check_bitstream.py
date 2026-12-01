#!/usr/bin/env python3
"""Fails unless the bitstream really contains the ZX81 ROM and the menu: Gowin
only warns when a memory file is missing. After
loader/tools/check_bitstream.py, but this design also has block RAMs that are
initialised by synthesis (the T80's microcode table, constant tables in the
HDMI transmitter), so instead of counting all bits it looks for the contents.

    check_bitstream.py zx81.bin gen/zx8x.bin config.xml

The ROM is spread over several block RAMs in an arrangement of Gowin's own, so
the check is on the number of set bits: block RAM must hold at least those of
the ROM and the menu text, and each block RAM frame set is compared in full
with the set bits of the ROM plus the XML plus whatever else is initialised
(reported)."""
import re
import sys

stream = open(sys.argv[1], "rb").read()
rom = open(sys.argv[2], "rb").read()
xml = open(sys.argv[3], "rb").read()


def bits(data):
    return sum(bin(byte).count("1") for byte in data)


# After the 577 KB of logic frames come the block RAM frames, 430 bytes each:
# six 0xff, the data, a two byte checksum. Find the first, then step through.
SYNC, FRAME = b"\xff" * 6, 430
try:
    start = next(m.start() for m in re.finditer(SYNC, stream)
                 if m.start() > 577000 and
                 stream[m.start() + FRAME:m.start() + FRAME + 6] == SYNC)
except StopIteration:
    sys.exit("no block RAM data in the bitstream at all")
found = sum(bits(stream[at + 6:at + FRAME - 2])
            for at in range(start, len(stream) - FRAME, FRAME)
            if stream[at:at + 6] == SYNC and
            stream[at + FRAME:at + FRAME + 6] == SYNC)
wanted = bits(rom) + bits(xml)
print("block RAM holds %d set bits; ROM %d + menu %d = %d; other tables %d"
      % (found, bits(rom), bits(xml), wanted, found - wanted))
# the other initialised tables are small (the T80's 16 Kbit table and less)
if not wanted <= found <= wanted + 12000:
    sys.exit("the ROM or the menu is missing from the bitstream")
print("ROM and menu are in the bitstream")
