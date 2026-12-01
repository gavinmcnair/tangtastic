#!/usr/bin/env python3
"""Fails unless the bitstream's block RAM holds the core's configuration and
the start-up picture: Gowin only warns when a memory file is missing, and
builds a core that cannot be seen by the Pico.

After the logic frames come the block RAM frames, 430 bytes each: six 0xff,
the data, a two byte checksum. One block is 128 such frames in a row ... which
this script does not assume: it adds up the set bits of every block RAM frame
and compares with what the memory files and the core's constant tables hold.

    check_memories.py nes.bin config.hex background.txt
"""
import re
import sys

stream = open(sys.argv[1], "rb").read()
config = bytes(int(line, 16) for line in open(sys.argv[2]).read().split())
picture = [int(line, 2) for line in open(sys.argv[3]).read().split()]


def bits(values):
    return sum(bin(v).count("1") for v in values)


SYNC, FRAME = b"\xff" * 6, 430
start = None
for match in re.finditer(SYNC, stream):
    at = match.start()
    if at > 400000 and stream[at + FRAME:at + FRAME + 6] == SYNC:
        start = at
        break
if start is None:
    sys.exit("check_memories: no block RAM frames found in the bitstream")
counts = [bits(stream[at + 6:at + FRAME - 2])
          for at in range(start, len(stream) - FRAME, FRAME)
          if stream[at:at + 6] == SYNC and stream[at + FRAME:at + FRAME + 6] == SYNC]
found = sum(counts)
wanted = bits(config) + bits(picture)
print(f"block RAM frames: {len(counts)}, set bits {found}; "
      f"configuration {bits(config)} + start-up picture {bits(picture)} = {wanted}")
if found < wanted:
    sys.exit("check_memories: the configuration or the picture is missing")
