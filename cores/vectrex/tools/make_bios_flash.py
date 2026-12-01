#!/usr/bin/env python3
"""make_bios_flash.py SYSTEM_ROM OUT_DIR

Turns the user's own Vectrex system ROM into the file the loader writes to the
board's flash: OUT_DIR/vectrex_system_0x680000.bin, 8192 bytes, the ROM as it
sits at E000-FFFF. The ROM is NOT part of this project and is never in the
bitstream.

  8192 bytes  taken as is (the usual dump: Mine Storm in E000-EFFF, system ROM
              in F000-FFFF)
  4096 bytes  a dump of F000-FFFF only: placed at the top, E000-EFFF filled
              with FF (the console then has no Mine Storm)
The reset vector (the last two bytes) must point into E000-FFFF."""
import sys, os
src, out = sys.argv[1], sys.argv[2]
d = open(src, 'rb').read()
if len(d) == 4096: d = b'\xff' * 4096 + d
if len(d) != 8192:
    sys.exit(f"{src}: {len(d)} bytes; a system ROM is 8192 (or 4096) bytes")
vec = (d[0x1ffe] << 8) | d[0x1fff]
if vec < 0xe000:
    sys.exit(f"reset vector {vec:#06x} is not in E000-FFFF: not a system ROM?")
os.makedirs(out, exist_ok=True)
open(os.path.join(out, 'vectrex_system_0x680000.bin'), 'wb').write(d)
print(f"vectrex_system_0x680000.bin written, reset vector {vec:#06x}")
