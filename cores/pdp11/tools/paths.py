#!/usr/bin/env python3
"""paths.py timing.html [n]: the violated paths of a Gowin report, grouped by
start and end. Run with python3 -I."""
import collections
import html
import re
import sys

page = open(sys.argv[1], errors="replace").read()
rows = [[re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", c))).strip()
         for c in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", r, re.S)]
        for r in re.findall(r"<tr[^>]*>(.*?)</tr>", page, re.S)]
bad = [c for c in rows if len(c) >= 9 and re.match(r"-\d+\.\d+$", c[1])]


def short(name):
    return re.sub(r"(_\d+)?_s\d+/\w+(\[\d+\])?$|/DOB?\[\d+\]$", "", name)


print(len(bad), "violated paths listed")
for key, n in collections.Counter(
        (short(c[2]), short(c[3]).rsplit("/", 1)[0], c[4], c[5], c[6]) for c in bad).most_common(30):
    print(n, *key)
for c in bad[:int(sys.argv[2]) if len(sys.argv) > 2 else 0]:
    print(c[1], c[2], "->", c[3], c[4], c[5], c[6], c[8])
