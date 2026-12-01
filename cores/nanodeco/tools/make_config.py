#!/usr/bin/env python3
"""config/nanodeco.xml -> gen/config.hex: gzip compressed, one byte per line,
zero padded to the size of the ROM in rtl/sysctrl_nd.v."""
import gzip
import pathlib
import sys
import xml.dom.minidom

root = pathlib.Path(__file__).resolve().parent.parent
size = 1024
text = (root / "config/nanodeco.xml").read_bytes()
xml.dom.minidom.parseString(text)          # must be well formed
packed = gzip.compress(text, compresslevel=9, mtime=0)
if len(packed) >= size:
    sys.exit(f"nanodeco.xml packs to {len(packed)} bytes, the ROM holds {size - 1}")
if len(text) >= 8191:
    sys.exit("nanodeco.xml is longer than the system reads")
data = packed + bytes(size - len(packed))
(root / "gen/config.hex").write_text("".join(f"{b:02x}\n" for b in data))
print(f"gen/config.hex: {len(text)} bytes of XML, {len(packed)} packed")
