#!/usr/bin/env python3
"""Galaxian's sound tables, from the VHDL of the MiSTer core in vendor/galaxian
into hex files for rtl/galaxian_sound.v: the fire and hit samples (8 KB each)
and the quarter sine of the three background oscillators."""
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent
out = root / "gen"
out.mkdir(exist_ok=True)
for name in ("HIT", "FIR"):
    text = (root / "vendor/galaxian" / (name + ".vhd")).read_text(errors="replace")
    body = text[text.index(":= (") + 4:]
    values = re.findall(r'X"([0-9A-Fa-f]{2})"', body)
    if len(values) != 8192:
        sys.exit(f"{name}.vhd: {len(values)} samples, expected 8192")
    (out / (name.lower() + ".hex")).write_text("".join(v.lower() + "\n" for v in values))
sine = (root / "vendor/galaxian/sine_package.vhd").read_text(errors="replace")
pairs = re.findall(r'when "([01]{7})" =>\s*table_value := (\d+);', sine)
table = {int(k, 2): int(v) for k, v in pairs}
if sorted(table) != list(range(128)):
    sys.exit("sine_package.vhd: table incomplete")
(out / "sine.hex").write_text("".join(f"{table[i]:04x}\n" for i in range(128)))
print("gen/hit.hex gen/fir.hex gen/sine.hex")
