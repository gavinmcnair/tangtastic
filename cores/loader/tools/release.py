#!/usr/bin/env python3
"""A menu release is two files: loader.bin and loader.sum, its checksum file
("TLSUM1 <size> <CRC32> <build>"). The system only ever writes into the board's
flash a menu whose bytes are the ones a loader.sum names
(design notes).

  release.py --sum out/loader.bin BUILD    write out/loader.sum (build.sh does)
  release.py DIRECTORY                     copy out/loader.bin and out/loader.sum
                                           into DIRECTORY (the web server's root)
Nothing here touches any hardware."""
import os
import shutil
import sys
import zlib

SIZE = 907418
START = b"\xff" * 22 + bytes.fromhex("a5c3 0600 0000 0000 081b")


def checked(path):
    data = open(path, "rb").read()
    if len(data) != SIZE or not data.startswith(START):
        sys.exit(f"{path}: not a {SIZE} byte bitstream for this board")
    return data


def line(data, build):
    return f"TLSUM1 {len(data)} {zlib.crc32(data):08x} {build}\n"


def main(args):
    if len(args) == 3 and args[0] == "--sum":
        build = int(args[2])
        if build <= 0:
            sys.exit("the build number must be a positive integer")
        data = checked(args[1])
        out = os.path.splitext(args[1])[0] + ".sum"
        with open(out, "w", newline="") as f:
            f.write(line(data, build))
        print(f"{out}: {line(data, build).strip()}")
    elif len(args) == 1 and not args[0].startswith("-"):
        here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "out")
        data = checked(os.path.join(here, "loader.bin"))
        said = open(os.path.join(here, "loader.sum"), newline="").read()
        fields = said.split()
        if len(fields) != 4 or said != line(data, int(fields[3])):
            sys.exit("out/loader.sum is not out/loader.bin's: build again")
        if not os.path.isdir(args[0]):
            sys.exit(f"{args[0]}: no such directory")
        # the checksum last: until it is there, the new menu is not written
        for name in ("loader.bin", "loader.sum"):
            part = os.path.join(args[0], "." + name + ".part")
            shutil.copyfile(os.path.join(here, name), part)
            os.chmod(part, 0o644)
            os.replace(part, os.path.join(args[0], name))
        print(f"released build {fields[3]} ({fields[2]}) to {args[0]}")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
