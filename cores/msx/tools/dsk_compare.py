#!/usr/bin/env python3
"""dsk_compare.py before.dsk after.img: which sectors of a 720 KB MSX-DOS image a run changed,
and the directory afterwards with each file checked for a whole cluster chain. Used on the
whole-core bench's disk_after.img. Both files are only read."""
import struct, sys

a, b = open(sys.argv[1], "rb").read(), open(sys.argv[2], "rb").read()
assert len(a) == len(b), "sizes differ"
changed = [i for i in range(len(a) // 512) if a[i * 512:(i + 1) * 512] != b[i * 512:(i + 1) * 512]]
print("changed sectors:", changed)
bps, spc, res, nfat, nroot = struct.unpack_from("<HBHBH", b, 11)
spf = struct.unpack_from("<H", b, 22)[0]
root, fat = bps * (res + nfat * spf), b[bps * res:bps * (res + spf)]
data = root + nroot * 32
print("both FAT copies equal:", fat == b[bps * (res + spf):bps * (res + 2 * spf)])


def entry(n):
    v = fat[n * 3 // 2] | fat[n * 3 // 2 + 1] << 8
    return v >> 4 if n & 1 else v & 0xfff


files = {}
for i in range(nroot):
    e = b[root + 32 * i:root + 32 * i + 32]
    if e[0] in (0, 0xe5) or e[11] & 0x18:
        continue
    name, size, c = e[:11].decode("ascii", "replace"), struct.unpack_from("<I", e, 28)[0], struct.unpack_from("<H", e, 26)[0]
    body = b""
    while 2 <= c < 0xff0 and len(body) < size:
        body += b[data + (c - 2) * spc * bps:data + (c - 1) * spc * bps]
        c = entry(c)
    files[name] = body[:size]
    print(f"  {name} {size:7d} {'chain ok' if len(body) >= size else 'CHAIN SHORT'}")
if "W       BAT" in files:
    print("W.BAT equals AUTOEXEC.BAT:", files["W       BAT"] == files.get("AUTOEXECBAT"), files["W       BAT"])
