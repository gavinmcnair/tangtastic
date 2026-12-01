#!/usr/bin/env python3
"""A copy of a disc that boots with the RAM Master utility (ROM slot 14) out of
the way, for software that needs the second processor.

  tube_boot_disc.py game.ssd copy.ssd

Why: the sideways RAM utility in the core's flash image and the second
processor do not get on; Elite's loader stops at a black screen (the same in
MAME with the same ROMs, 2026-11-28). The copy's !BOOT first takes the utility
out of the machine's ROM table (one byte, &2AF in the host, written with OSWORD
6 so that it also works from the second processor), until the machine is reset.
The original disc is not written. Only !BOOT files that are typed in
(*EXEC, boot option 3) and have room in their sectors are handled."""
import pathlib
import sys

SECTOR = 256
# *BASIC, then: write 0 to &FFFF02AF (the ROM type table's entry for slot 14)
LINES = (b"*BASIC\r"
         b"DIM B% 8:!B%=&FFFF02AF:B%?4=0\r"
         b"A%=6:X%=B%:Y%=B% DIV 256:CALL &FFF1\r")


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    source, out = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    if out.exists() and out.samefile(source):
        sys.exit("the copy must be another file")
    d = bytearray(source.read_bytes())
    if (d[SECTOR + 6] >> 4) & 3 != 3:
        sys.exit("this disc does not boot with *EXEC !BOOT")
    count = d[SECTOR + 5] // 8
    entries = []
    for i in range(count):
        n, m = 8 + 8 * i, SECTOR + 8 + 8 * i
        name = bytes(c & 0x7f for c in d[n:n + 7]).rstrip()
        entries.append((name.upper(), chr(d[n + 7] & 0x7f), m,
                        d[m + 4] | d[m + 5] << 8 | ((d[m + 6] >> 4) & 3) << 16,
                        d[m + 7] | (d[m + 6] & 3) << 8))
    boot = [e for e in entries if e[0] == b"!BOOT" and e[1] == "$"]
    if not boot:
        sys.exit("no $.!BOOT")
    _, _, m, length, start = boot[0]
    new = LINES + bytes(d[start * SECTOR:start * SECTOR + length])
    total = (d[SECTOR + 6] & 3) << 8 | d[SECTOR + 7]
    limit = min([e[4] for e in entries if e[4] > start] + [total])
    if start * SECTOR + len(new) > limit * SECTOR or len(new) > 0xffff:
        sys.exit("!BOOT has no room to grow on this disc")
    d[start * SECTOR:start * SECTOR + len(new)] = new
    d[m + 4], d[m + 5] = len(new) & 255, len(new) >> 8
    out.write_bytes(d)
    print(f"made {out}: !BOOT {length} -> {len(new)} bytes")


main()
