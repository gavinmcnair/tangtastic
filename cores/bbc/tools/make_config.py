#!/usr/bin/env python3
"""config.xml -> gen/config.hex (4096 bytes, zero padded) for bbc_sysctrl.
The Pico takes plain XML if it starts with '<' and is 100..8191 bytes; the
core's ROM holds 4095 plus the terminating zero."""
import pathlib
import sys
import xml.dom.minidom

root = pathlib.Path(__file__).resolve().parent.parent
data = (root / "config.xml").read_bytes()
if not data.startswith(b"<") or not 100 <= len(data) < 4096:
    sys.exit(f"config.xml must start with '<' and be 100..4095 bytes, is {len(data)}")
if b"\0" in data:
    sys.exit("config.xml holds a zero byte")
xml.dom.minidom.parseString(data)           # well formed
out = root / "gen" / "config.hex"
out.parent.mkdir(exist_ok=True)
out.write_text("".join(f"{b:02x}\n" for b in data.ljust(4096, b"\0")))
print(f"{out}: {len(data)} bytes of XML")
