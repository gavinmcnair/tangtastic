#!/usr/bin/env python3
"""decl_order.py IVERILOG-COMMAND...   (run from gb/, on a copy of the sources)

Some vendored files use signals before declaring them. Icarus Verilog 13
refuses that; Gowin 1.9.11.03 is worse: a name first met in a port connection
becomes a new one bit net, the later declaration is dropped with "WARN
(EX3638) already implicitly declared", and the signal arrives undriven. In
cart.v that disconnects every mapper select. This moves each such declaration
up to just after the module's port list, until Icarus accepts the sources.
It was used once to make patches/declaration_order.patch.
"""
import re
import subprocess
import sys

command = sys.argv[1:]
seen = set()
for round_ in range(40):
    result = subprocess.run(command, capture_output=True, text=True)
    pairs = []
    lines = result.stderr.splitlines()
    for i, line in enumerate(lines):
        m = re.search(r"Unable to bind wire/reg/memory `(\w+)", line)
        m = m or re.search(r"Net (\w+) is not defined", line)
        m = m or re.search(r"Could not find variable ``(\w+)'' in", line)
        if m and i + 1 < len(lines):
            d = re.match(r"(\S+?):(\d+):\s+: A symbol with that name was declared here", lines[i + 1])
            if d:
                pairs.append((d.group(1), int(d.group(2)), m.group(1)))
    pairs = sorted(set(pairs))
    if not pairs:
        print(result.stderr)
        sys.exit(result.returncode)
    byfile = {}
    for path, number, name in pairs:
        byfile.setdefault(path, {}).setdefault(number, set()).add(name)
    for path, decls in byfile.items():
        src = open(path).read().split("\n")
        early = {}                       # module start line -> declarations
        for number in sorted(decls):
            index = number - 1
            text = src[index]
            m = re.match(r"^(\s*)(wire|reg)\b(\s*signed)?(\s*\[[^\]]*\])?\s*(.*)$", text)
            if not m:
                sys.exit("%s:%d: cannot move: %s" % (path, number, text))
            indent, kind, signed, width, rest = m.groups()
            prefix = "%s%s%s" % (kind, signed or "", " " + width.strip() if width else "")
            names = re.match(r"(\w+)\s*(=?)(.*)$", rest)
            if names.group(2) == "=":          # wire x = expression
                name = names.group(1)
                decl = "%s %s;" % (prefix, name)
                src[index] = "%sassign %s =%s" % (indent, name, names.group(3))
                if kind == "reg":
                    sys.exit("%s:%d: initialised reg" % (path, number))
            else:                              # one or more plain names
                if ";" not in rest:
                    sys.exit("%s:%d: declaration over several lines" % (path, number))
                body, tail = rest.split(";", 1)
                if "=" in body:
                    sys.exit("%s:%d: cannot move: %s" % (path, number, text))
                decl = "%s %s;" % (prefix, body.strip())
                src[index] = "%s// declared above: %s%s" % (indent, body.strip(), tail)
            # the module this line belongs to
            start = max(i for i in range(index) if re.match(r"\s*module\b", src[i]))
            early.setdefault(start, []).append(decl)
        for start in sorted(early, reverse=True):
            end = next(i for i in range(start, len(src)) if re.search(r"\)\s*;\s*(//.*)?$", src[i]))
            marker = "// declarations moved up: they are used before their old place"
            src[end + 1:end + 1] = ["", marker] + early[start]
        open(path, "w").write("\n".join(src))
        print("%s: moved %s" % (path, ", ".join(sorted(set().union(*decls.values())))))
sys.exit("not finished")
