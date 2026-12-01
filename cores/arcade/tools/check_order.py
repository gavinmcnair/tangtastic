#!/usr/bin/env python3
"""check_order.py FILE.v|FILE.sv...: signals used above their declaration.
Gowin may silently disconnect such a signal (it removed Donkey Kong's sprite
DMA that way). A rough, line based check: it reports, for each module, the
wires and registers whose name appears before the line that declares them."""
import re
import sys

KEY = r"(?:wire|reg|logic|integer)"
bad = 0
for path in sys.argv[1:]:
    text = open(path, encoding="latin-1").read()
    # comments out, line numbers kept
    text = re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group(0).count("\n"), text, flags=re.S)
    text = re.sub(r"//[^\n]*", "", text)
    lines = text.split("\n")
    start = 0
    for end, line in enumerate(lines + ["endmodule"]):
        if not re.match(r"\s*endmodule", line):
            continue
        body = lines[start:end]
        header_end = next((i for i, l in enumerate(body) if ");" in l), 0)
        declared = {}
        for i, l in enumerate(body):
            for m in re.finditer(r"(?<![\w.])" + KEY + r"\s+(?:signed\s+)?(?:\[[^\]]*\]\s*)*"
                                 r"([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*)\s*(?=[;=\[,)])", l):
                for name in re.split(r"\s*,\s*", m.group(1)):
                    declared.setdefault(name, i)
        for name, at in declared.items():
            for i in range(header_end + 1, at):
                if re.search(r"(?<![\w.'])" + name + r"(?![\w])(?!\s*\()", body[i]) and \
                        not re.search(r"\.\s*" + name + r"\s*\(", body[i]):
                    print(f"{path}:{start + i + 1}: {name} used before its declaration "
                          f"on line {start + at + 1}")
                    bad += 1
                    break
        start = end + 1
sys.exit(1 if bad else 0)
