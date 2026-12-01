#!/usr/bin/env python3
"""fix_netlist.py in.v out.v

Makes a GHDL netlist acceptable to Gowin 1.9.11.03, which stops on the Game
Boy audio unit's netlist with "ERROR (SP00018) ... error bus name set".

Cause, found by bisection: GHDL names its wires n1, n2, ... and Gowin makes
internal nets with names of the same form, which then collide. The fix only
renames identifiers: n<number> becomes ghdl_n<number>, and escaped
identifiers (\\a.b ) become plain ones (esc_a_b). No logic changes.
"""
import re
import sys

text = open(sys.argv[1]).read()
if "ghdl_n" in text or re.search(r"(?<![A-Za-z0-9_])esc_", text):
    sys.exit("%s: already contains the new names" % sys.argv[1])

# comments carry VHDL paths and positions; leave them alone
parts = re.split(r"(/\*.*?\*/|//[^\n]*)", text, flags=re.S)
numbered = 0
for i in range(0, len(parts), 2):
    parts[i], count = re.subn(r"(?<![A-Za-z0-9_$'\\.])n(\d+)(?![A-Za-z0-9_])",
                              r"ghdl_n\1", parts[i])
    numbered += count
text = "".join(parts)

plain = {}
for name in sorted(set(re.findall(r"\\(\S+)", text))):
    new = "esc_" + re.sub(r"[^A-Za-z0-9_]", "_", name)
    if new in plain.values():
        sys.exit("%s: two names become %s" % (sys.argv[1], new))
    plain[name] = new
text = re.sub(r"\\(\S+)\s", lambda m: plain[m.group(1)] + " ", text)

# proof that only names changed: undoing the renaming gives the original back
# (apart from the blank after an escaped name, which may be any whitespace)
original = re.sub(r"(\\\S+)\s", r"\1 ", open(sys.argv[1]).read())
escaped = {new: "\\" + name + " " for name, new in plain.items()}
undone = text.replace("ghdl_n", "n")
undone = re.sub(r"(?<![A-Za-z0-9_])(esc_\w+) ",
                lambda m: escaped.get(m.group(1), m.group(0)), undone)
if undone != original:
    sys.exit("%s: undoing the renaming does not give the original back" % sys.argv[1])

open(sys.argv[2], "w").write(text)
print("%s: %d wire references and %d escaped names renamed"
      % (sys.argv[2], numbered, len(plain)))
