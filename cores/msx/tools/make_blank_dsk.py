#!/usr/bin/env python3
"""A blank, empty 720 KB MSX-DOS floppy image (FAT12, media F9) for a first mount test.
make_blank_dsk.py out.dsk"""
import struct, sys
img = bytearray(720 * 1024)
bs = bytearray(512)
bs[0:3] = b"\xeb\xfe\x90"
bs[3:11] = b"MSXBLANK"
struct.pack_into("<HBHBHHBHHHL", bs, 11, 512, 2, 1, 2, 112, 1440, 0xF9, 3, 9, 2, 0)
# an MSX calls the boot sector at offset 0x1E: without a RET there the machine runs into
# zeros and hangs on a blank screen (seen in MAME with the first form of this disk)
bs[0x1e] = 0xC9
bs[510:512] = b"\x55\xaa"
img[0:512] = bs
for fat in (1, 4):
    img[fat * 512:fat * 512 + 3] = b"\xf9\xff\xff"
img[7 * 512:7 * 512 + 32] = b"MSXBLANK   " + bytes([0x08]) + bytes(20)
open(sys.argv[1], "wb").write(img)
