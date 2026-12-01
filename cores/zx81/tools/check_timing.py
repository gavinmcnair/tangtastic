#!/usr/bin/env python3
"""Prints Gowin's clock speeds and fails if any timing path is violated, or if
a clock the constraints name is missing from the report (after
loader/tools/check_timing.py). check_timing.py impl/pnr/zx81_tr_content.html"""
import html
import re
import sys

page = open(sys.argv[1], errors="replace").read()
rows = [[re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", cell))).strip()
         for cell in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", row, re.S)]
        for row in re.findall(r"<tr[^>]*>(.*?)</tr>", page, re.S)]

violations = {}
speeds = {}
for cells in rows:
    # clock speeds: number, clock name, constraint, actual, levels, entity
    if len(cells) == 6 and cells[2].endswith("(MHz)") and cells[3].endswith("(MHz)"):
        need = float(cells[2].split("(")[0])
        got = float(cells[3].split("(")[0])
        speeds[cells[1]] = (need, got)
        print("%s: needs %s, reaches %s" % (cells[1], cells[2], cells[3]))
    for kind in ("Setup", "Hold"):
        if cells and cells[0] == "Numbers of %s Violated Endpoints" % kind:
            violations[kind.lower()] = int(cells[1])
if len(violations) != 2:
    sys.exit("timing report not understood")
for clock in ("clk_sys", "clk_pixel"):
    if clock not in speeds:
        sys.exit("no result for %s: is the constraint still attached?" % clock)
slow = [c for c, (need, got) in speeds.items() if got < need]
print(", ".join("%d %s violations" % (n, k) for k, n in violations.items()))
if slow:
    print("too slow: " + ", ".join(slow))
sys.exit(1 if slow or any(violations.values()) else 0)
