#!/usr/bin/env python3
"""Fails unless cpc_xml.hex (the OSD menu built into the core) is the gzip of cpc.xml.
check_menu_hex.py upstream/TangCPC/src/mcu"""
import gzip
import sys
from pathlib import Path

folder = Path(sys.argv[1])
packed = bytes(int(line, 16) for line in (folder / "cpc_xml.hex").read_text().split())
if gzip.decompress(packed) != (folder / "cpc.xml").read_bytes():
    sys.exit("cpc_xml.hex does not match cpc.xml: run tools/gen_menu_hex.py")
if len(packed) > 2048:
    sys.exit("the menu does not fit the 2048 byte ROM in sysctrl.v")
print(f"menu: cpc_xml.hex matches cpc.xml ({len(packed)} bytes)")
