#!/usr/bin/env python3
"""timing_paths.py REPORT_tr_content.html [count] [clock]: the worst setup paths of a Gowin
timing report as a table, and the cells along each of the first few."""
import html, re, sys
t = open(sys.argv[1], encoding="utf-8", errors="replace").read()
n = int(sys.argv[2]) if len(sys.argv) > 2 else 10
def text(x):
    return html.unescape(re.sub(r"<[^>]+>", "", x)).strip()
i = t.find("Setup Paths Table")
i = t.find("Setup Paths Table", i + 20)
rows = re.findall(r"<tr[^>]*>(.*?)</tr>", t[i:t.find("Hold Paths Table", i + 20)], re.S)
for r in rows[:n + 1]:
    c = [text(x) for x in re.findall(r"<td[^>]*>(.*?)</td>", r, re.S)]
    if c:
        print("  ".join(c[:6]), c[-1])
for k in range(1, 4):
    m = re.search(r"Path%d</h3>(.*?)(?:Path%d</h3>|Hold Analysis)" % (k, k + 1), t, re.S)
    if not m:
        continue
    seg = m.group(1)
    j = seg.find("Data Arrival Path")
    j2 = seg.find("Data Required Path", j)
    print("--- path", k)
    for r in re.findall(r"<tr[^>]*>(.*?)</tr>", seg[j:j2], re.S):
        c = [text(x) for x in re.findall(r"<td[^>]*>(.*?)</td>", r, re.S)]
        if c:
            print("   ", "  ".join(c))
