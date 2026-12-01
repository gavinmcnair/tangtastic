#!/usr/bin/env python3
"""The tightest setup paths of a Gowin timing report.

    tools/worst_paths.py impl/pnr/md_tr_content.html [count]
"""
import html
import re
import sys

page = open(sys.argv[1], errors="replace").read()
# the setup table only (the hold table follows it)
a = page.find('name="Setup_Slack_Table"')
b = page.find('name="Hold_Slack_Table"')
if 0 <= a < b:
    page = page[a:b]
rows = [[re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", c))).strip()
         for c in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", r, re.S)]
        for r in re.findall(r"<tr[^>]*>(.*?)</tr>", page, re.S)]
paths = [r for r in rows if len(r) >= 8 and r[0].isdigit()
         and re.match(r"^-?\d+\.\d+$", r[1])]
show = int(sys.argv[2]) if len(sys.argv) > 2 else 15
seen = set()
for r in sorted(paths, key=lambda r: float(r[1])):
    key = (r[2], r[3])
    if key in seen:
        continue
    seen.add(key)
    print(f"{r[1]:>8} {r[4]}>{r[5]}  {r[2]} -> {r[3]}  delay {r[-1]}")
    if len(seen) >= show:
        break
