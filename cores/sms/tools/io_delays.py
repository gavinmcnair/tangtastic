#!/usr/bin/env python3
"""io_delays.py A.sdf B.sdf : the delays of the paths the timing report leaves
out because the pins are not constrained (the SDRAM in the package and the SD
card), compared between two builds. Built from Gowin's delay files
(set_option -gen_sdf 1): from every input buffer through logic to the first
register or block RAM pin, and from every register to every output buffer.
Figures are the slow (maximum) and fast (minimum) corners, in ns, wires and
logic only (not the registers' own clock to output or setup)."""
import collections
import re
import sys


def load(path):
    text = open(path).read()
    wires, cells = collections.defaultdict(list), {}
    for chunk in re.split(r"\n  \(CELL\b", text):
        kind = re.search(r'\(CELLTYPE "([^"]+)"\)', chunk)
        if not kind:
            continue
        name = re.search(r"\(INSTANCE ?([^\s()]*)\)", chunk)
        name = name.group(1).replace("\\", "") if name else ""
        for a, b, d in re.findall(r"\(INTERCONNECT (\S+) (\S+) (\(.*\))\)", chunk):
            v = [float(x) for t in re.findall(r"\(([^()]*)\)", d) for x in t.split(":") if x]
            wires[a.replace("\\", "")].append((b.replace("\\", ""), min(v), max(v)))
        arcs = collections.defaultdict(list)
        for a, b, d in re.findall(r"\(IOPATH (\([^()]*\)|\S+) (\S+) (\(.*\))\)", chunk):
            v = [float(x) for t in re.findall(r"\(([^()]*)\)", d) for x in t.split(":") if x]
            arcs[a].append((b, min(v), max(v)))
        cells[name] = (kind.group(1), arcs)
    return wires, cells


def split(pin):
    cell, _, port = pin.rpartition("/")
    return cell, port


def walk(wires, cells, start):
    """every endpoint reached from an output pin: {pin: (min, max)}"""
    ends, todo, best = {}, [(start, 0.0, 0.0)], {}
    while todo:
        pin, lo, hi = todo.pop()
        for to, a, b in wires.get(pin, []):
            x, y = lo + a, hi + b
            old = best.get(to)
            if old and old[0] <= x and old[1] >= y:
                continue
            if old:
                x, y = min(x, old[0]), max(y, old[1])
            best[to] = (x, y)
            cell, port = split(to)
            kind, arcs = cells.get(cell, ("?", {}))
            through = arcs.get(port, []) if re.match(r"(LUT|ALU|MUX2|INV)", kind) else []
            if through:
                for out, c, d in through:
                    todo.append((cell + "/" + out, x + c, y + d))
            else:
                ends[to] = (x, y)
    return ends


def paths(path):
    wires, cells = load(path)
    result = {}
    for pin in wires:
        cell, port = split(pin)
        kind = cells.get(cell, ("?", {}))[0]
        if re.search(r"(IBUF|IOBUF)", kind) and port == "O":
            for end, d in walk(wires, cells, pin).items():
                result[("in", cell, end)] = d
        elif re.match(r"(DFF|OSER)", kind) and port.startswith("Q"):
            for end, d in walk(wires, cells, pin).items():
                c = split(end)[0]
                if re.search(r"(OBUF|IOBUF|TBUF)", cells.get(c, ("?", {}))[0]):
                    result[("out", cell, end)] = d
    return result


a, b = paths(sys.argv[1]), paths(sys.argv[2])
groups = collections.defaultdict(lambda: [[], [], 0])
for tag, data in ((0, a), (1, b)):
    for (way, start, end), d in data.items():
        pad = start if way == "in" else split(end)[0]
        name = re.sub(r"_\d+(?=_|$)", "", re.sub(r"_(iobuf|ibuf|obuf)$", "", pad))
        port = re.sub(r"\[\d+\]", "", split(end)[1])
        groups[(way, name, port)][tag].append(d)
print("%-4s %-22s %-5s | %-28s | %-28s" % ("way", "pins", "port",
      "A: paths, fastest, slowest", "B: paths, fastest, slowest"))
for key in sorted(groups):
    cols = []
    for tag in (0, 1):
        v = groups[key][tag]
        cols.append("%4d %8.3f %8.3f" % (len(v), min(x for x, y in v), max(y for x, y in v))
                    if v else "   -")
    print("%-4s %-22s %-5s | %-28s | %-28s" % (key + tuple(cols)))
changed = [(abs(b[k][1] - a[k][1]), k, a[k], b[k]) for k in a if k in b]
print("paths only in A: %d, only in B: %d, in both: %d" %
      (len(set(a) - set(b)), len(set(b) - set(a)), len(changed)))
for d, k, x, y in sorted(changed, reverse=True)[:12]:
    print("largest change %.3f: %s %s -> %s  A %.3f/%.3f  B %.3f/%.3f" % ((d,) + k + x + y))
