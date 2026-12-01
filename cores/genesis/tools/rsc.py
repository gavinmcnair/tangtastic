#!/usr/bin/env python3
"""Prints the per-module resource tree of a Gowin synthesis (*_syn_rsc.xml).

    tools/rsc.py FILE.xml [max_depth] [min_lut]

Numbers are synthesis estimates, own + children.
"""
import sys
import xml.etree.ElementTree as ET

KEYS = ("Lut", "Alu", "Ssram", "Register", "Bsram", "Dsp")


def totals(node):
    own = {}
    for k in KEYS:
        v = node.get(k)
        # a value like "12(3)" is total(own)
        own[k] = float(v.split("(")[0]) if v else 0.0
    return own


def walk(node, depth, max_depth, min_lut):
    t = totals(node)
    kids = [c for c in node if c.tag == "SubModule" or c.tag == "Module"]
    sub = {k: sum(walk_sum(c)[k] for c in kids) for k in KEYS}
    total = {k: t[k] + sub[k] for k in KEYS}
    if total["Lut"] + total["Alu"] >= min_lut or total["Bsram"] > 0 or depth == 0:
        name = node.get("name", node.tag)
        print("%-40s lut %6d alu %5d ssram %4d reg %6d bsram %3d dsp %s" % (
            "  " * depth + name, total["Lut"], total["Alu"], total["Ssram"],
            total["Register"], total["Bsram"], total["Dsp"]))
    if depth < max_depth:
        for c in sorted(kids, key=lambda c: -(walk_sum(c)["Lut"] + walk_sum(c)["Alu"])):
            walk(c, depth + 1, max_depth, min_lut)


def walk_sum(node):
    t = totals(node)
    for c in node:
        if c.tag in ("SubModule", "Module"):
            s = walk_sum(c)
            for k in KEYS:
                t[k] += s[k]
    return t


def main():
    root = ET.parse(sys.argv[1]).getroot()
    max_depth = int(sys.argv[2]) if len(sys.argv) > 2 else 3
    min_lut = int(sys.argv[3]) if len(sys.argv) > 3 else 50
    tops = [root] if root.tag in ("Module", "SubModule") else list(root)
    for n in tops:
        walk(n, 0, max_depth, min_lut)


if __name__ == "__main__":
    main()
