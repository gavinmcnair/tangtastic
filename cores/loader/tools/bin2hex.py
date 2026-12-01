#!/usr/bin/env python3
"""program.bin PREFIX -> PREFIX0.hex .. PREFIX3.hex: byte n of every 32-bit
word goes to lane n; 16384 lines each, zero padded."""
import pathlib
import sys

data = pathlib.Path(sys.argv[1]).read_bytes()
SIZE = 65536
if len(data) > SIZE:
    sys.exit(f"program is {len(data)} bytes, memory holds {SIZE}")
print(f"program: {len(data)} of {SIZE} bytes")
data = data.ljust(SIZE, b"\0")
for lane in range(4):
    pathlib.Path(f"{sys.argv[2]}{lane}.hex").write_text(
        "".join(f"{b:02x}\n" for b in data[lane::4]))
