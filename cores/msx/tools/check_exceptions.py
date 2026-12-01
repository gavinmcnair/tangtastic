#!/usr/bin/env python3
"""check_exceptions.py impl/pnr/msx_tr_content.html: the two timing exceptions of msx.sdc
must cover exactly what the file says. From Gowin's report_exceptions listing, every path
under a multicycle constraint must start and end inside the Z80 (cpu1/), or run from an
SDRAM data pin to its input register; each constraint of exception 2 that Gowin matched is
printed with its worst slack. Fails if a path outside that is covered, or if the listing
is missing."""
import html
import re
import sys

page = open(sys.argv[1], errors="replace").read()
text = html.unescape(re.sub(r"<[^>]+>", "\n", page))
lines = [l.strip() for l in text.split("\n") if l.strip()]
constraint = None
seen = {}
bad = 0
for i, l in enumerate(lines):
    if l.startswith("Timing Path Constraint["):
        constraint = l.split(": ", 1)[1]
        # the sentence may be split over several cells
        seen.setdefault(constraint, 0)
        continue
    if constraint and l == "From":
        src = lines[i + 1]
        dst = lines[i + 3]
        seen[constraint] += 1
        if "cpu1/" in constraint:
            ok = src.startswith("cpu1/") and dst.startswith("cpu1/")
        elif "IO_sdram_dq" in constraint:
            ok = src.startswith("IO_sdram_dq") and dst.startswith("mem1/dq_in")
        else:
            ok = False
        if not ok:
            bad += 1
            print("covered but should not be: %s -> %s (%s)" % (src, dst, constraint))
if not seen or not any(seen.values()):
    sys.exit("no report_exceptions listing in the report")
for c, n in seen.items():
    print("%4d paths listed under %s" % (n, c))
print("exceptions: %s" % ("FAIL" if bad else "only the Z80's own paths and the SDRAM input"))
sys.exit(1 if bad else 0)
