#!/usr/bin/env python3
"""check_log.py out/build.log: fails on the Gowin warnings that mean a design
is not what the source says, in files this project wrote."""
import re
import sys

OURS = ("pce_tn20k_top.v", "companion_pce.v", "cart_loader.v", "hid_pce.v",
        "sysctrl_pce.v", "companion_rom_loader.v", "joypad.v",
        "pce_sdram_bank2.v", "pce_sdram_bank2_client.v")
# EX3638 used before declared, EX3937 / EX3988 truncated or unconnected,
# EX1998 no driver, NL0002 swept away is normal
FATAL = ("EX3638",)
bad = []
for line in open(sys.argv[1], errors="replace"):
    m = re.match(r"WARN\s+\((\w+)\)", line)
    if not m:
        continue
    code = m.group(1)
    if "can't open" in line.lower() or "cannot open" in line.lower():
        bad.append(line)
    elif any("/" + f + '"' in line for f in OURS):
        if code in FATAL or code in ("EX1998", "EX3791", "EX3670", "EX2420"):
            print("note:", line.rstrip()[:220])
            if code in FATAL:
                bad.append(line)
if bad:
    sys.exit("build log has fatal warnings:\n" + "".join(bad))
print("build log: no fatal warnings in this project's files")
