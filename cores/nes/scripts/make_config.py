#!/usr/bin/env python3
"""config/nes.xml -> config.hex (2048 bytes, zero padded) for sysctrl_nes.

The Pico accepts plain XML when it starts with '<' and is between 100 and 8191
bytes long, ending at the first zero byte. Comments are not sent.

Usage: make_config.py nes.xml config.hex
"""
import sys
import xml.dom.minidom

data = open(sys.argv[1], "rb").read()
xml.dom.minidom.parseString(data)                 # at least well formed
# indentation costs ROM and SPI time, and means nothing
data = b"".join(line.strip() + b"\n" for line in data.splitlines() if line.strip())
if not data.startswith(b"<") or not 100 <= len(data) < 2048 or b"\0" in data:
    sys.exit(f"{sys.argv[1]} must start with '<' and be 100..2047 bytes, is {len(data)}")
open(sys.argv[2], "w").write("".join(f"{b:02x}\n" for b in data.ljust(2048, b"\0")))
print(f"{sys.argv[2]}: {len(data)} bytes of XML")
