#!/usr/bin/env python3
"""disks.py: makes deploy/PDP-11/disk*/ from software/. Run with python3 -I.

RK05: a pack is 4872 sectors of 512 bytes, and this core's RK11 starts unit n at
sector n * 6144 of the image. RL02: 20480 sectors. The kit images are shorter
than a pack, so they are filled out with zeros: the core refuses any access past
the end of the file."""
import hashlib
import pathlib
import shutil

root = pathlib.Path(__file__).resolve().parent.parent
sw = root / "software"
out = root / "deploy" / "PDP-11"
SECTOR, PACK, UNIT = 512, 4872, 6144


def pad(data, sectors):
    if len(data) > sectors * SECTOR:
        raise SystemExit("image larger than its slot")
    return data + bytes(sectors * SECTOR - len(data))


def put(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    print("%s  %s (%d bytes)" % (hashlib.sha256(data).hexdigest(),
                                 path.relative_to(root), len(data)))


v6 = [(sw / "v6" / ("unix%d_v6_rk.dsk" % n)).read_bytes() for n in range(4)]
put(out / "disk" / "UNIX V6.rk", pad(v6[0], PACK))
put(out / "disk" / "UNIX V6 with sources.rk",
    b"".join(pad(d, UNIT) for d in v6[:3]) + pad(v6[3], PACK))
# needs the firmware to put .rl files in drive 1 (porting notes): until then
# choose it from the core's menu
put(out / "disk-rl" / "UNIX V7.rl", pad((sw / "v7" / "unix_v7_rl.dsk").read_bytes(), 20480))
shutil.copyfile(sw / "v6" / "AncientUnix.pdf", out / "AncientUnix-licence.pdf")
