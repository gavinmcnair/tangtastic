#!/usr/bin/env python3
"""check_bitstream.py bitstream.bin build_log src_dir

Gowin only warns when a memory file is missing, leaving an empty ROM. This
fails unless the log reports no unreadable file and the block RAM section of
the bitstream holds exactly as many set bits as the three memory files
together (config.hex, text.hex, boot_rom.hex): they are the only block RAMs
with initial contents, so a missing or truncated one changes the sum. The
method is loader/tools/check_bitstream.py's. (Gowin 1.9.11.03 Education
encrypts its netlists, so the RAMs cannot be checked one by one there.)
"""
import re
import sys

stream = open(sys.argv[1], "rb").read()
log = open(sys.argv[2], errors="replace").read()
src = sys.argv[3]

missing = [line for line in log.splitlines() if "Cannot open file" in line]
if missing:
    sys.exit("missing memory file:\n" + "\n".join(missing))

wanted = {}
for name in ("config.hex", "text.hex", "boot_rom.hex"):
    values = open("%s/%s" % (src, name)).read().split()
    wanted[name] = sum(bin(int(v, 16)).count("1") for v in values)
    if wanted[name] == 0:
        sys.exit("%s is empty" % name)

# After the 577 KB of logic frames come the block RAM frames, 430 bytes each:
# six 0xff, the data, a two byte checksum. Find the first, then step through.
SYNC, FRAME = b"\xff" * 6, 430
start = next((m.start() for m in re.finditer(SYNC, stream)
              if m.start() > 577000
              and stream[m.start() + FRAME:m.start() + FRAME + 6] == SYNC), None)
if start is None:
    sys.exit("no block RAM section in the bitstream (all memories empty?)")
found = sum(sum(bin(byte).count("1") for byte in stream[at + 6:at + FRAME - 2])
            for at in range(start, len(stream) - FRAME, FRAME)
            if stream[at:at + 6] == SYNC and stream[at + FRAME:at + FRAME + 6] == SYNC)

total = sum(wanted.values())
what = ", ".join("%s %d" % item for item in wanted.items())
if found != total:
    sys.exit("bitstream block RAM holds %d set bits, expected %d (%s)" % (found, total, what))
print("block RAM contents: %d set bits as expected (%s)" % (found, what))
