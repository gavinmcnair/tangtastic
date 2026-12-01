#!/usr/bin/env python3
"""Prints Gowin's clock speeds and fails if any timing path is violated.
check_timing.py impl/pnr/loader_tr_content.html"""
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
sys.exit(1 if any(violations.values()) else 0)
