#!/usr/bin/env python3
"""dsk_autoexec.py source.dsk dest.dsk "line" ["line"...]: a copy of a 720 KB MSX-DOS disk image
with AUTOEXEC.BAT's contents replaced (at most one cluster), for the whole-core bench's disk
tests. The source is only read; the copy belongs in sim/ work folders, never in a commit."""
import struct, sys
src, dst, lines = sys.argv[1], sys.argv[2], sys.argv[3:]
d = bytearray(open(src, "rb").read())
bps, spc, res, nfat, nroot = struct.unpack_from("<HBHBH", d, 11)
spf = struct.unpack_from("<H", d, 22)[0]
root = bps * (res + nfat * spf)
data = root + nroot * 32
text = "".join(l + "\r\n" for l in lines).encode("ascii")
for i in range(nroot):
    e = root + 32 * i
    if d[e:e + 11] == b"AUTOEXECBAT":
        clu = struct.unpack_from("<H", d, e + 26)[0]
        print("old:", bytes(d[data + (clu - 2) * spc * bps:][:struct.unpack_from("<I", d, e + 28)[0]]))
        assert len(text) <= spc * bps
        a = data + (clu - 2) * spc * bps
        d[a:a + spc * bps] = text.ljust(spc * bps, b"\0")
        struct.pack_into("<I", d, e + 28, len(text))
        break
else:
    sys.exit("no AUTOEXEC.BAT")
open(dst, "wb").write(d)
