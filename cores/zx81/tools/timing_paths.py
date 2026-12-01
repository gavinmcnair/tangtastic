#!/usr/bin/env python3
"""Lists violated timing paths of a Gowin report, grouped:
timing_paths.py impl/pnr/sms_tr_content.html [count]"""
import collections
import html
import re
import sys

page = open(sys.argv[1], errors="replace").read()
rows = [[re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", c))).strip()
         for c in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", r, re.S)]
        for r in re.findall(r"<tr[^>]*>(.*?)</tr>", page, re.S)]
bad = [r for r in rows if len(r) >= 8 and r[0].isdigit()
       and re.match(r"^-\d+\.\d+$", r[1])]
show = int(sys.argv[2]) if len(sys.argv) > 2 else 30
for r in bad[:show]:
    print(f"{r[1]} {r[2]} -> {r[3]}  delay {r[-1]}")
groups = collections.Counter(
    ("/".join(r[2].split("/")[:4]), "/".join(r[3].split("/")[:4])) for r in bad)
print(len(bad), "listed violated paths")
for key, n in groups.most_common():
    print(n, key)
