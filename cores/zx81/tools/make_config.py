#!/usr/bin/env python3
"""config.xml -> gen/config.hex (4096 bytes, zero padded) for sysctrl_zx81.v.

Also checks that every <list>/<toggle> default equals the reset value the core
gives that variable, so the core behaves the same before the Companion sets it.
"""
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

root = pathlib.Path(__file__).resolve().parent.parent
data = (root / "config.xml").read_bytes()
# the Pico takes plain XML if it starts with '<' and is 100..8191 bytes
if not data.startswith(b"<") or not 100 <= len(data) < 4096:
    sys.exit("config.xml must start with '<' and be 100..4095 bytes, is %d" % len(data))
if any(b > 127 or b == 0 for b in data):
    sys.exit("config.xml must be plain ASCII")
tree = ET.fromstring(data)
if tree.get("name") != "ZX81":
    sys.exit("config name must be ZX81")

rtl = (root / "rtl" / "sysctrl_zx81.v").read_text()
names = dict(re.findall(r'"(\w)": (\w+) <=', rtl))
reset = rtl[rtl.index("if (reset) begin"):rtl.index("end else begin")]
values = {n: int(v) for n, v in re.findall(r"(\w+) <= \d'[bd](\d+);", reset)}
seen = []
for e in tree.iter():
    if e.tag in ("list", "toggle"):
        i = e.get("id")
        if i not in names:
            sys.exit("config.xml sets '%s', which the core does not know" % i)
        want = int(e.get("default"))
        if values[names[i]] != want:
            sys.exit("'%s': default %d in config.xml, %d in the core"
                     % (i, want, values[names[i]]))
        seen.append(i)
if len(seen) != len(set(seen)):
    sys.exit("a variable appears twice in config.xml")
slots = sorted(int(e.get("index")) for e in tree.iter("fileselector"))
if slots != [0, 1, 2, 3]:
    sys.exit("file selectors must use slots 0..3, found %s" % slots)
actions = {a.get("name") for a in tree.iter("action") if a.get("name")}
for e in tree.iter():
    a = e.get("action")
    if a and a not in actions:
        sys.exit("unknown action %s" % a)

out = root / "gen" / "config.hex"
out.parent.mkdir(exist_ok=True)
out.write_text("".join("%02x\n" % b for b in data.ljust(4096, b"\0")))
print("%s: %d bytes of XML, %d settings" % (out.name, len(data), len(seen)))
