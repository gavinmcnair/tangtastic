#!/usr/bin/env python3
"""check_menu.py misc/pdp2011nano_xml.hex

Fails unless the menu ROM image unpacks to well-formed XML with the expected
system name, fits the 2048-byte ROM, and every list default is one of its
entries. Run with python3 -I."""
import gzip
import sys
import xml.etree.ElementTree as ET

data = bytes(int(x, 16) for x in open(sys.argv[1]).read().split())
if len(data) > 2048:
    sys.exit(f"menu is {len(data)} bytes, the ROM holds 2048")
if data[:3] != b"\x1f\x8b\x08" or data[3] & ~0x08:
    sys.exit("menu is not a gzip stream the firmware accepts")
root = ET.fromstring(gzip.decompress(data))
if root.tag != "config" or root.get("name") != "PDP2011Nano":
    sys.exit("unexpected config name")
for item in root.iter("list"):
    values = [e.get("value") for e in item.findall("listentry")]
    if item.get("default") not in values:
        sys.exit(f"list {item.get('label')}: default is not an entry")
print(f"menu: {len(data)} of 2048 bytes, XML well formed")
