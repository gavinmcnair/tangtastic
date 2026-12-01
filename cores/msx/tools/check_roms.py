#!/usr/bin/env python3
"""check_roms.py out/msx.bin: are the BIOS, sub-ROM, logo/menu ROM and the configuration ROM in the
bitstream? (Gowin only warns when a $readmemh file is missing; method of loader/tools/check_bitstream.py.)
Counts the set bits in the block RAM frames and compares with the bits of the hex files; the rest
(VDP tables, other initialised memories) is reported and must not change unless sources change."""
import re, sys, pathlib
root = pathlib.Path(__file__).resolve().parent.parent
stream = open(sys.argv[1], "rb").read()
def hexbits(p): return sum(bin(int(x, 16)).count("1") for x in open(p).read().split())
src = root / "upstream/fpga/src"
parts = {"bios": hexbits(src / "bios_msx2p.hex"), "subrom": hexbits(src / "16k_msx2p_subrom.hex"),
         "logo+menu": hexbits(src / "16k_msx2p_fm_logo_menu.hex"), "config": hexbits(root / "gen/config.hex")}
SYNC, FRAME = b"\xff" * 6, 430
start = next(m.start() for m in re.finditer(SYNC, stream)
             if m.start() > 577000 and stream[m.start() + FRAME:m.start() + FRAME + 6] == SYNC)
found = 0
for at in range(start, len(stream) - FRAME, FRAME):
    if stream[at:at + 6] == SYNC and stream[at + FRAME:at + FRAME + 6] == SYNC:
        found += sum(bin(b).count("1") for b in stream[at + 6:at + FRAME - 2])
wanted = sum(parts.values())
print("set bits in block RAM frames:", found, " expected from the four ROM files:", wanted, parts)
print("difference (other initialised memories):", found - wanted)
sys.exit(0 if found >= wanted else 1)
