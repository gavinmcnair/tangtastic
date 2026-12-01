#!/usr/bin/env python3
"""timing_paths.py out/timing.html: the failing paths, one per distinct shape."""
import html
import re
import sys

page = open(sys.argv[1], errors="replace").read()
seen = set()
for row in re.findall(r"<tr[^>]*>(.*?)</tr>", page, re.S):
    c = [re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", x))).strip()
         for x in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", row, re.S)]
    if len(c) >= 9 and c[0].isdigit() and c[1].startswith("-"):
        key = (re.sub(r"\d+", "N", c[2]), re.sub(r"\d+", "N", c[3]), c[4], c[5])
        if key not in seen:
            seen.add(key)
            print("slack %s  %s -> %s  (%s -> %s)" % (c[1], c[2], c[3], c[4], c[5]))
