#!/usr/bin/env python3
"""Disc images for the simulations, our own content, written to gen/sim/.
Every 256 byte sector is filled so that it can be told from every other."""
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import mkdisk  # noqa: E402

out = pathlib.Path(__file__).resolve().parent.parent / "gen" / "sim"
out.mkdir(parents=True, exist_ok=True)


def pattern(tag, bytes_):
    data = bytearray()
    for s in range((bytes_ + 255) // 256):
        sector = bytearray((tag * 31 + s * 7 + i * (1 + s % 5)) & 0xff for i in range(256))
        sector[0:4] = bytes([tag, s & 0xff, s >> 8, 0x5a])
        data += sector
    return data[:bytes_]


def catalogue(image, at, title, sectors, files=0):
    """a DFS catalogue in the two 256 byte sectors at offset "at" """
    image[at:at + 512] = bytes(512)
    image[at:at + 8] = title.encode().ljust(8)[:8]
    image[at + 261] = files * 8
    image[at + 262] = 0x30 | (sectors >> 8)
    image[at + 263] = sectors & 0xff


def save(name, data):
    (out / name).write_bytes(bytes(data))


a = pattern(1, 204800)
catalogue(a, 0, "ASIDE", 800)
save("a.ssd", a)

b = pattern(2, 409600)                      # 80 tracks, two sides
catalogue(b, 0, "BSIDE0", 800)
catalogue(b, 2560, "BSIDE1", 800)
save("b.dsd", b)

c = pattern(3, 204800)                      # 40 tracks, two sides
catalogue(c, 0, "CSIDE0", 400)
catalogue(c, 2560, "CSIDE1", 400)
save("c40.dsd", c)

p = pattern(4, 204800)                      # 40 track one side, padded out
catalogue(p, 0, "PADDED", 400)
save("p40.ssd", p)

t = pattern(5, 10496)                       # cut short: 20 blocks and a half
catalogue(t, 0, "SHORT", 800)
save("t.ssd", t)

# one disc MMB: 8 KB table, one 200 KB disc
m = pattern(6, 212992)
m[0:8192] = bytes(8192)
m[0:8] = bytes([0, 0, 0, 0, 0, 0, 0, 0])
m[16:32] = b"ONE DISC".ljust(15, b"\0") + b"\x0f"
for n in range(1, 511):
    m[16 + n * 16 + 15] = 0xff
save("m.mmb", m)

# a card image: boot sector signature, over 400 KB
f = pattern(7, 1048576)
f[0:3] = b"\xeb\x3c\x90"
f[510:512] = b"\x55\xaa"
save("fat.img", f)
# for the whole machine: a disc that starts by itself, saves, and loads back
boot = (b'*BASIC\r'
        b'PRINT "BOOT ";"OK"\r'
        b'FOR I%=0 TO 255:?(&3000+I%)=I% EOR &A5:NEXT\r'
        b'*SAVE SAVED 3000 +100\r'
        b'*LOAD SAVED 4000\r'
        b'PRINT "READ";"BACK ";?&4000;" ";?&4001;" ";?&40FF\r'
        b'*INFO SAVED\r')
save("boot.ssd", mkdisk.side("BOOTTEST", [("$.!BOOT", boot, 0, 0)],
                             mkdisk.BOOT["exec"]))

# two sides with different files: *.:2 lists the second
one = mkdisk.side("SIDEONE", [("$.!BOOT", b'*BASIC\rPRINT "DSD ";"OK"\r', 0, 0),
                              ("$.ZEROSID", bytes(range(256)) * 4, 0x3000, 0)],
                  mkdisk.BOOT["exec"])
two = mkdisk.side("SIDETWO", [("$.TWOSIDE", bytes(range(255, -1, -1)) * 30,
                               0x3000, 0)])
save("sides.dsd", mkdisk.interleave(one, two))
# the same disc inside a one disc MMB, and that MMB as BEEB.MMB on a small FAT
# card image, for the two ways a card sized file is read
one_disc = bytearray(8192) + bytearray((out / "boot.ssd").read_bytes())
one_disc[16:32] = b"BOOTTEST".ljust(15, b"\0") + b"\x0f"
for n in range(1, 511):
    one_disc[16 + n * 16 + 15] = 0xff
save("boot.mmb", one_disc)

SPC, RESERVED, FATS, ROOT, FATSIZE = 4, 1, 2, 512, 2
card = bytearray(1024 * 1024)
card[0:3] = b"\xeb\x3c\x90"
card[3:11] = b"MSDOS5.0"
card[11:13] = (512).to_bytes(2, "little")
card[13] = SPC
card[14:16] = RESERVED.to_bytes(2, "little")
card[16] = FATS
card[17:19] = ROOT.to_bytes(2, "little")
card[19:21] = (len(card) // 512).to_bytes(2, "little")
card[21] = 0xf8
card[22:24] = FATSIZE.to_bytes(2, "little")
card[54:62] = b"FAT12   "
card[510:512] = b"\x55\xaa"
root = (RESERVED + FATS * FATSIZE) * 512
data = root + ROOT * 32
entry = bytearray(32)
entry[0:11] = b"BEEB    MMB"
entry[11] = 0x20
entry[26:28] = (2).to_bytes(2, "little")
entry[28:32] = len(one_disc).to_bytes(4, "little")
card[root:root + 32] = entry
clusters = (len(one_disc) + SPC * 512 - 1) // (SPC * 512)
chain = [0xff8, 0xfff] + [c + 3 for c in range(clusters - 1)] + [0xfff]
fat = bytearray(FATSIZE * 512)
for i, value in enumerate(chain):
    at = i * 3 // 2
    if i & 1:
        fat[at] = (fat[at] & 0x0f) | ((value << 4) & 0xf0)
        fat[at + 1] = value >> 4
    else:
        fat[at] = value & 0xff
        fat[at + 1] = (fat[at + 1] & 0xf0) | (value >> 8)
for copy in range(FATS):
    at = (RESERVED + copy * FATSIZE) * 512
    card[at:at + len(fat)] = fat
card[data:data + len(one_disc)] = one_disc
save("bootcard.img", card)
(out / "bootcard.offset").write_text(f"{data}\n")
print("test images in gen/sim/")
