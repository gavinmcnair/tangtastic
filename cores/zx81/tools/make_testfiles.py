#!/usr/bin/env python3
"""The files the simulations mount, into sim/out/: .p files made from
software/*.bas, a colour file, a character file, a changed ROM and a .o file."""
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(root / "tools"))
import mkp  # noqa: E402

out = root / "sim" / "out"
out.mkdir(parents=True, exist_ok=True)
for name in ("welcome", "sound"):
    (out / (name + ".p")).write_bytes(
        mkp.p_file((root / "software" / (name + ".bas")).read_text()))
# CHROMA81 .col: 1024 bytes of character colours, then the mode/border byte
(out / "test.col").write_bytes(bytes((i * 7 + 3) & 0xFF for i in range(1024)) + b"\x05")
(out / "test.chr").write_bytes(bytes((i * 11 + 5) & 0xFF for i in range(1024)))
rom = bytearray((root / "gen" / "zx8x.bin").read_bytes())
rom[0x1E00 + 0x3F * 8 + 3] ^= 0x42          # one row of the letter Z
(out / "alt.rom").write_bytes(bytes(rom))
(out / "test.o").write_bytes(bytes((i * 13 + 1) & 0xFF for i in range(700)))
print("sim/out: test files written")
