#!/usr/bin/env python3
"""Writes the contents of the block RAMs that start filled, one byte per line,
for check_config_rom.py: the bootloader (from the INIT values in
bootloader_init.vh) and the blank EEPROM (2048 bytes of 0xff)."""
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent
text = (root / "gen/uzetang/rtl/bootloader_init.vh").read_text()
values = re.findall(r"`define\s+BOOTINIT_[EO]_[0-9A-F]{2}\s+256'h([0-9A-Fa-f_]+)", text)
if len(values) != 128:
    sys.exit(f"expected 128 bootloader INIT values, found {len(values)}")
data = b"".join(bytes.fromhex(v.replace("_", "").zfill(64)) for v in values)
(root / "gen/bootloader.hex").write_text("".join(f"{b:02x}\n" for b in data))
(root / "gen/eeprom_blank.hex").write_text("ff\n" * 2048)
