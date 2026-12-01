#!/usr/bin/env python3
"""check_declared.py FILE...

Fails if a signal is named above its declaration in the same module: Gowin only
warns (EX3638) and may leave it unconnected. A quick check before a build; the
build log is checked as well."""
import re
import sys

KEY = r'\b(?:wire|reg|integer|logic|localparam|genvar)\b'
bad = 0
for name in sys.argv[1:]:
    text = open(name).read()
    # comments and strings out, line numbers kept
    text = re.sub(r'/\*.*?\*/', lambda m: '\n' * m.group().count('\n'), text, flags=re.S)
    text = re.sub(r'//[^\n]*', '', text)
    text = re.sub(r'"[^"\n]*"', '""', text)
    for module in re.finditer(r'\bmodule\b.*?\bendmodule\b', text, re.S):
        body, first = module.group(), text.count('\n', 0, module.start()) + 1
        lines = body.split('\n')
        declared = {}
        for n, line in enumerate(lines):
            for m in re.finditer(KEY + r'\s*(?:signed\s*)?(?:\[[^\]]*\]\s*)*([^;)=]*(?:=[^;]*)?)', line):
                # names of a declaration list: each at the start or after a comma
                part = re.sub(r'\{[^{}]*\}|\([^()]*\)|\[[^\]]*\]', '', m.group(1))
                for item in part.split(','):
                    w = re.match(r'\s*(?:signed\s+)?([A-Za-z_]\w*)', item)
                    if w and w.group(1) not in ('wire', 'reg', 'signed', 'input', 'output', 'inout'):
                        declared.setdefault(w.group(1), n)
        for fn in re.findall(r'\b(?:function|task)\b[^;(]*?([A-Za-z_]\w*)\s*[(;]', body):
            declared.pop(fn, None)
        for sig, at in declared.items():
            for n, line in enumerate(lines[:at]):
                # .port(...) names are not signals
                if re.search(r'(?<![.\w\'])' + sig + r'\b', line):
                    print(f"{name}:{first + n}: {sig} is declared further down (line {first + at})")
                    bad += 1
                    break
sys.exit(1 if bad else 0)
