#!/usr/bin/env python3
"""iocheck.py impl/pnr/vectrex_tr_content.html: for every SDRAM pin signal,
finds in Gowin's timing report the register at the other end of the pad and
fails unless it sits in that pad's own I/O cell. Needs the report_timing lines
of vectrex.sdc. (pce/tools/iocheck.py of this project with this core's pins.)"""
import html
import re
import sys

page = open(sys.argv[1], errors="replace").read()
text = html.unescape(re.sub(r"<[^>]+>", " ", re.sub(r"</tr>", "\n", page)))
lines = [re.sub(r"\s+", " ", l).strip() for l in text.split("\n") if l.strip()]
site = re.compile(r"\bIO[TBLR]\d+\[\w\]|\bR\d+C\d+\[\d\]\[\w\]")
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
    # (site, node) pairs in order
    nodes = re.findall(r"(IO[TBLR]\d+\[\w\]|R\d+C\d+\[\d\]\[\w\]) (\S+)", blk)
    if "sdram" in dst and "buf" in dst:           # register -> pad
        reg = [(n, s) for s, n in nodes if n.startswith(src + "/")]
        pad = [s for s, n in nodes if n.startswith(dst + "/")]
        if reg and pad:
            kind = "oe" if "dq_oen" in src else "out"
            found.setdefault((dst, kind), set()).add((src, reg[0][1], pad[-1]))
    elif "sdram" in src and "buf" in src:         # pad -> register
        reg = [(n, s) for s, n in nodes if n.startswith(dst + "/")]
        pad = [s for s, n in nodes if n.startswith(src + "/")]
        if reg and pad:
            found.setdefault((src, "in"), set()).add((dst, reg[-1][1], pad[0]))
    i = k

want = [("O_sdram_%s_obuf" % n, "out") for n in
        ["addr_%d" % a for a in range(11)] + ["ba_0"] +
        ["dqm_%d" % a for a in range(4)] + ["ras_n", "cas_n", "wen_n"]]
want += [("IO_sdram_dq_%d_iobuf" % a, k) for a in range(32) for k in ("out", "oe", "in")]
# O_sdram_ba[1] and O_sdram_cs_n are constants (only banks 0 and 1 are used;
# every command has chip select low) and O_sdram_cke is tied high: none of the
# three has a register.
bad = 0
for key in want:
    got = found.get(key)
    if not got:
        print("not in the report: %s %s" % key)
        bad += 1
        continue
    for reg, rs, ps in sorted(got):
        ok = rs == ps
        bad += not ok
        if len(sys.argv) > 2 or not ok:
            print("%-24s %-3s register %-24s at %-10s pad cell %-8s %s" %
                  (key[0], key[1], reg, rs, ps, "ok" if ok else "NOT IN THE I/O CELL"))
print("I/O cells: %d of %d register-pad connections checked, %d bad"
      % (len(want) - bad, len(want), bad))
sys.exit(1 if bad else 0)
