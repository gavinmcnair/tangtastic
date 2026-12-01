#!/usr/bin/env python3
"""make_config.py config.xml out.hex

config.xml -> 2048 bytes of gzip, zero padded, for rtl/sysctrl_gb.v. The
Pico accepts a gzip header with no flags other than "file name"
(sysctrl.c); this writes no flags and no time, so builds are repeatable.
"""
import gzip
import sys
import xml.dom.minidom

SIZE = 2048
data = open(sys.argv[1], "rb").read()
xml.dom.minidom.parseString(data)                       # well formed
if not data.startswith(b"<"):
    sys.exit("config.xml must start with '<'")
packed = gzip.compress(data, compresslevel=9, mtime=0)
packed = packed[:3] + b"\x00" + packed[4:]              # flags
assert gzip.decompress(packed) == data
if len(packed) > SIZE:
    sys.exit("config.xml packs to %d bytes, the ROM holds %d" % (len(packed), SIZE))
open(sys.argv[2], "w").write("".join("%02x\n" % b for b in packed.ljust(SIZE, b"\0")))
print("%s: %d bytes of XML, %d packed" % (sys.argv[2], len(data), len(packed)))
