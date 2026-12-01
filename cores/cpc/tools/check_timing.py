#!/usr/bin/env python3
"""Prints Gowin's clock speeds and fails if any timing path is violated, if a
constraint did not apply, or if the tool met a clock nobody described.
check_timing.py impl/pnr/TangCPC_tr_content.html gowin.log"""
import html
import re
import sys

page = open(sys.argv[1], errors="replace").read()
rows = [[re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", cell))).strip()
         for cell in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", row, re.S)]
        for row in re.findall(r"<tr[^>]*>(.*?)</tr>", page, re.S)]
violations = {}
for cells in rows:
    # clock speeds: number, clock name, constraint, actual, levels, entity
    if len(cells) == 6 and cells[2].endswith("(MHz)") and cells[3].endswith("(MHz)"):
        print(f"{cells[1]}: needs {cells[2]}, reaches {cells[3]}")
    for kind in ("Setup", "Hold"):
        if cells and cells[0] == f"Numbers of {kind} Violated Endpoints":
            violations[kind.lower()] = int(cells[1])
if len(violations) != 2:
    sys.exit("timing report not understood")
print(", ".join(f"{n} {kind} violations" for kind, n in violations.items()))
log = open(sys.argv[2], errors="replace").read()
# TA1132: an undescribed clock; TA2xxx and CT warnings: a constraint was ignored
bad = [l for l in log.splitlines() if re.search(r"\(TA\d+\)|\(CT\d+\)|\.sdc", l) and re.search(r"WARN|ERROR", l)]
for line in bad:
    print(line)
sys.exit(1 if any(violations.values()) or bad else 0)
