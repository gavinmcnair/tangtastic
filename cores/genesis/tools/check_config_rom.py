#!/usr/bin/env python3
"""check_config_rom.py out/md.bin gen/config.hex
(method and code from this project's sms/tools)

Fails unless the configuration ROM is really in the bitstream: Gowin only warns
when a memory file is missing. (Method of loader/tools/check_bitstream.py.)
The bits set in the block RAM section of the bitstream must be those of
config.hex plus those of the design's other initialised block ROM, which does
not change unless the sources do."""
import re
import sys

# set bits of the other initialised block ROM in this design, measured on a
# build (the check reports the figure if it differs)
OTHER_ROM_BITS = 9763

stream = open(sys.argv[1], "rb").read()
config = bytes(int(line, 16) for line in open(sys.argv[2]))


def bits(data):
    return sum(bin(byte).count("1") for byte in data)


# after the logic frames come the block RAM frames, 430 bytes each: six 0xff,
# the data, a two byte checksum
SYNC, FRAME = b"\xff" * 6, 430
start = next(m.start() for m in re.finditer(SYNC, stream)
             if m.start() > 577000 and
             stream[m.start() + FRAME:m.start() + FRAME + 6] == SYNC)
found = sum(bits(stream[at + 6:at + FRAME - 2])
            for at in range(start, len(stream) - FRAME, FRAME)
            if stream[at:at + 6] == SYNC and
            stream[at + FRAME:at + FRAME + 6] == SYNC)
if OTHER_ROM_BITS is None:
    sys.exit(f"measure: block RAM section holds {found} set bits; configuration "
             f"{bits(config)}; others {found - bits(config)}")
wanted = bits(config) + OTHER_ROM_BITS
if found != wanted:
    sys.exit(f"bitstream block RAM holds {found} set bits, expected {wanted} "
             f"({bits(config)} of the configuration + {OTHER_ROM_BITS}): is the "
             "configuration ROM missing? If the sources changed on purpose, "
             f"OTHER_ROM_BITS would now be {found - bits(config)}")
print(f"the configuration ROM is in the bitstream ({found} bits, "
      f"{bits(config)} of them the configuration)")
