#!/usr/bin/env python3
"""make_config.py config.xml out.hex: the XML gzip compressed, one byte per
line, zero padded to the size of the ROM in rtl/sysctrl_pce.v."""
import gzip
import pathlib
import sys
import xml.dom.minidom

size = 1024
text = pathlib.Path(sys.argv[1]).read_bytes()
xml.dom.minidom.parseString(text)          # must be well formed
packed = gzip.compress(text, compresslevel=9, mtime=0)
if len(packed) >= size:
    sys.exit(f"config.xml packs to {len(packed)} bytes, the ROM holds {size - 1}")
if len(text) >= 8191:
    sys.exit("config.xml is longer than the Pico reads")
data = packed + bytes(size - len(packed))
pathlib.Path(sys.argv[2]).write_text("".join(f"{b:02x}\n" for b in data))
print(f"config ROM: {len(text)} bytes of XML, {len(packed)} packed")
