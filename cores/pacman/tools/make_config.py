#!/usr/bin/env python3
"""config/pacman.xml -> gen/config.hex: gzip compressed, one byte per line, zero
padded to the size of the ROM in rtl/sysctrl_pacman.v. (From arcade/tools.)"""
import gzip
import pathlib
import sys
import xml.dom.minidom

root = pathlib.Path(__file__).resolve().parent.parent
xml_path = root / "config/pacman.xml"
out = root / "gen"
size = 1024
text = xml_path.read_bytes()
xml.dom.minidom.parseString(text)          # must be well formed
packed = gzip.compress(text, compresslevel=9, mtime=0)
if len(packed) >= size:
    sys.exit(f"config.xml packs to {len(packed)} bytes, the ROM holds {size - 1}")
if len(text) >= 8191:
    sys.exit("config.xml is longer than the Pico reads")
out.mkdir(parents=True, exist_ok=True)
data = packed + bytes(size - len(packed))
(out / "config.hex").write_text("".join(f"{b:02x}\n" for b in data))
(out / "config.xml.gz").write_bytes(packed)
print(f"{out.relative_to(root)}/config.hex: {len(text)} bytes of XML, {len(packed)} packed")
