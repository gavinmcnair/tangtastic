#!/usr/bin/env python3
"""iocheck.py impl/pnr/nanodeco_tr_content.html: lists, for the SDRAM pin paths
in Gowin's timing report (the report_timing lines of nanodeco.sdc), whether the
register at the other end of each pad sits in that pad's I/O cell. Information
only: whether the pins meet timing is the report's slack. Method from
pce/tools/iocheck.py of this project."""
import html
import re
import sys

page = open(sys.argv[1], errors="replace").read()
text = html.unescape(re.sub(r"<[^>]+>", " ", re.sub(r"</tr>", "\n", page)))
lines = [re.sub(r"\s+", " ", l).strip() for l in text.split("\n") if l.strip()]
found = {}          # (pad, kind) -> set of (register, register site, pad site)
i = 0
while i < len(lines):
    if lines[i] != "Path Summary:":
        i += 1
        continue
    j = i
    while lines[j] != "From":
        j += 1
    src = lines[j + 1]
    dst = lines[j + 3]
    k = j
    while not lines[k].startswith("Data Arrival Path"):
        k += 1
    rows = []
    while not lines[k].startswith("Data Required Path"):
        rows.append(lines[k])
        k += 1
    blk = " ".join(rows)
    nodes = re.findall(r"(IO[TBLR]\d+\[\w\]|R\d+C\d+\[\d\]\[\w\]) (\S+)", blk)
    if "sdram" in dst and "buf" in dst:           # register -> pad
        reg = [(n, s) for s, n in nodes if n.startswith(src + "/")]
        pad = [s for s, n in nodes if n.startswith(dst + "/")]
        if reg and pad:
            found.setdefault((dst, "out"), set()).add((src, reg[0][1], pad[-1]))
    elif "sdram" in src and "buf" in src:         # pad -> register
        reg = [(n, s) for s, n in nodes if n.startswith(dst + "/")]
        pad = [s for s, n in nodes if n.startswith(src + "/")]
        if reg and pad:
            found.setdefault((src, "in"), set()).add((dst, reg[-1][1], pad[0]))
    i = k

inside = total = 0
for key in sorted(found):
    for reg, rs, ps in sorted(found[key]):
        total += 1
        inside += rs == ps
        if len(sys.argv) > 2:
            print("%-24s %-3s %-40s at %-10s pad %-8s" % (key[0], key[1], reg, rs, ps))
print("SDRAM pin paths in the report: %d, with the register in the pad's I/O cell: %d"
      % (total, inside))
