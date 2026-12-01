#!/usr/bin/env python3
"""config.xml -> gen/config.hex (1024 bytes, zero padded) for sysctrl_loader."""
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent.parent
data = (root / "config.xml").read_bytes()
# the Pico takes plain XML if it starts with '<' and is at least 100 bytes
if not data.startswith(b"<") or not 100 <= len(data) < 1024:
    sys.exit(f"config.xml must start with '<' and be 100..1023 bytes, is {len(data)}")
out = root / "gen" / "config.hex"
out.parent.mkdir(exist_ok=True)
out.write_text("".join(f"{b:02x}\n" for b in data.ljust(1024, b"\0")))
print(f"{out}: {len(data)} bytes of XML")
