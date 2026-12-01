#!/usr/bin/env python3
"""Are the ROM contents in the bitstream? Gowin only warns when a memory file is
missing, so this compares two builds.

  check_rom.py bits BITSTREAM.bin            set bits in the block RAM frames
  check_rom.py invert SRCDIR                 invert the four ROM files of a build folder
                                             (BIOS, font, menu, key table) and say what
                                             the count of set bits must then change by
Use: build; copy build/src to another folder; invert it; build that; the difference of
the two counts must be the figure printed (README, "ROM contents").

Copyright (C) 2026. GPL-3.0-or-later. The frame walk is that of
loader/tools/check_bitstream.py of this project.
"""
import re
import sys

FILES = {'bios16.hex': 16, 'vga8x16.hex': 8, 'config.hex': 8, 'hid_table.hex': 8}


def block_ram_bits(name):
    stream = open(name, 'rb').read()
    sync, frame = b'\xff' * 6, 430
    start = next(m.start() for m in re.finditer(sync, stream)
                 if m.start() > 577000 and stream[m.start() + frame:m.start() + frame + 6] == sync)
    return sum(bin(int.from_bytes(stream[at + 6:at + frame - 2], 'big')).count('1')
               for at in range(start, len(stream) - frame, frame)
               if stream[at:at + 6] == sync and stream[at + frame:at + frame + 6] == sync)


def main(argv):
    if len(argv) == 2 and argv[0] == 'bits':
        print(block_ram_bits(argv[1]))
        return
    if len(argv) == 2 and argv[0] == 'invert':
        total = 0
        for name, width in FILES.items():
            path = '%s/%s' % (argv[1], name)
            words = [int(w, 16) for w in open(path).read().split()]
            mask = (1 << width) - 1
            # a column that is the same in every word may be left out of the memory
            used = [b for b in range(width) if len({(w >> b) & 1 for w in words}) == 2]
            change = sum(len(words) - 2 * sum((w >> b) & 1 for w in words) for b in used)
            with open(path, 'w') as f:
                f.writelines('%0*x\n' % (width // 4, w ^ mask) for w in words)
            print('%-14s %5d words, %2d of %2d bit columns vary: change %+d' %
                  (name, len(words), len(used), width, change))
            total += change
        print('the count of set bits must change by %+d' % total)
        return
    sys.exit(__doc__)


if __name__ == '__main__':
    main(sys.argv[1:])
