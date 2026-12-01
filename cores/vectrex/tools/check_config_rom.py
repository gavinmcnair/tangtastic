#!/usr/bin/env python3
"""check_config_rom.py BITSTREAM.bin HEXFILE...

Fails unless the initialised block ROMs are really in the bitstream: Gowin only
warns when a memory file is missing. The bits set in the block RAM section of
the bitstream must be exactly those of the files given (the configuration ROM
and Galaxian's two sample ROMs: every other block RAM starts empty).
(Method of loader/tools/check_bitstream.py, by way of sms/tools.)"""
import re
import sys

stream = open(sys.argv[1], "rb").read()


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
parts = []
for name in sys.argv[2:]:
    parts.append((name, bits(bytes(int(line, 16) for line in open(name)))))
wanted = sum(count for _, count in parts)
if found != wanted:
    sys.exit(f"bitstream block RAM holds {found} set bits, expected {wanted} "
             + " + ".join(f"{count} ({name})" for name, count in parts)
             + ": is a ROM missing?")
print(f"the ROM contents are in the bitstream ({found} bits: "
      + ", ".join(f"{count} of {name}" for name, count in parts) + ")")
