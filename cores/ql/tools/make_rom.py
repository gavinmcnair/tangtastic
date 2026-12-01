#!/usr/bin/env python3
"""make_rom.py: gen/minerva.rom, the file for the card: Minerva 1.98a1 from
upstream/Minerva (GPL-2.0), padded with FF to 48 KiB. A file the Microdrive
slot starts the QL from is this followed by a cartridge image (.ql). SPDX-License-Identifier:
GPL-3.0-only"""
import hashlib
from pathlib import Path

root = Path(__file__).resolve().parent.parent
rom = (root / "upstream/Minerva/ROM/1.98a1.bin").read_bytes()
assert len(rom) <= 49152
rom += b"\xff" * (49152 - len(rom))
(root / "gen").mkdir(exist_ok=True)
(root / "gen/minerva.rom").write_bytes(rom)
print("gen/minerva.rom: sha256", hashlib.sha256(rom).hexdigest())
