#!/usr/bin/env python3
"""Checks, on Gowin's post place-and-route netlist, what the timing exception on
the speech chip (bbc.sdc) relies on: no register in bbc_micro/GenSpeech.Inst_
Speech, the multipliers' input registers included, can change on a clock edge at
which speech_clken is low.

  check_speech_enable.py .../bbcfull.vo

For each flip-flop, with speech_clken = 0 and everything else unknown: its clock
enable must work out to 0 (or, with no enable, D must equal Q for every value of
what it depends on, checked by splitting on one net at a time), and a synchronous reset or set must work out to 0. For each
multiplier with a registered input, its CE must work out to 0. Fails (exit 1) on
anything else, including a cell it does not know."""
import itertools
import re
import sys

PREFIX = "\\bbc_micro/GenSpeech.Inst_Speech/"
ENABLE = "\\bbc_micro/GenSpeech.speech_clken"

text = open(sys.argv[1], encoding="latin-1").read()


def clean(net):
    net = net.strip()
    m = re.match(r"(\\\S+)\s*(\[\d+\])?$", net)
    if m:
        return m.group(1) + (m.group(2) or "")
    return net.replace(" ", "")


alias = {}
for a, b in re.findall(r"^assign\s+(.+?)\s*=\s*(.+?);", text, re.M):
    alias[clean(a)] = clean(b)

cells, driver = {}, {}
for m in re.finditer(r"^([A-Z][A-Z0-9_]*)\s+(\\\S+|\w+)\s*\(\n(.*?)\n\);", text, re.M | re.S):
    kind, name, body = m.groups()
    ports = {p: clean(n) for p, n in re.findall(r"\.(\w+)\(([^(){}]*)\)", body)}
    cells[name] = (kind, ports, {})
    for p in ("Q", "F", "O", "SUM"):
        if p in ports:
            driver[ports[p]] = name
for name, param, value in re.findall(r"^defparam\s+(\\\S+|\w+)\s+\.(\w+)=([^;]+);", text, re.M):
    if name in cells:
        cells[name][2][param] = value.strip()


def resolve(net):
    seen = 0
    while net in alias and seen < 100:
        net, seen = alias[net], seen + 1
    return net


def init_bits(value):
    m = re.match(r"(\d+)'h([0-9A-Fa-f]+)", value)
    return int(m.group(2), 16)


def value(net, fixed, memo):
    """0, 1 or None (unknown) for a net, given fixed values of some nets."""
    net = resolve(net)
    if net in fixed:
        return fixed[net]
    if net == "GND":
        return 0
    if net == "VCC":
        return 1
    if net in memo:
        return memo[net]
    memo[net] = None
    out = None
    name = driver.get(net)
    if name:
        kind, ports, params = cells[name]
        if kind.startswith("LUT"):
            n = int(kind[3])
            table = init_bits(params["INIT"])
            ins = [value(ports[f"I{i}"], fixed, memo) for i in range(n)]
            results = {table >> sum(b << i for i, b in enumerate(c)) & 1
                       for c in itertools.product(*[(0, 1) if v is None else (v,) for v in ins])}
            out = results.pop() if len(results) == 1 else None
        elif kind.startswith("MUX2"):
            s = value(ports["S0"], fixed, memo)
            a = value(ports["I0"], fixed, memo)
            b = value(ports["I1"], fixed, memo)
            out = (b if s else a) if s is not None else (a if a == b else None)
    memo[net] = out
    return out


def unfixed(net, fixed, memo):
    """A net at the end of net's cone that is still needed to know its value."""
    stack, seen = [resolve(net)], set()
    while stack:
        n = stack.pop()
        if n in seen or value(n, fixed, memo) is not None:
            continue
        seen.add(n)
        name = driver.get(n)
        if name and cells[name][0].startswith(("LUT", "MUX2")):
            stack += [resolve(m) for p, m in cells[name][1].items() if p.startswith(("I", "S"))]
        else:
            return n
    return None


def holds(net, wanted, fixed):
    """True if net is `wanted` whatever the unfixed nets are: split on one at a
    time until the value is known."""
    memo = {}
    v = value(net, fixed, memo)
    if v is not None:
        return v == wanted
    n = unfixed(net, fixed, memo)
    assert n is not None, "a loop in the logic"
    return all(holds(net, wanted, {**fixed, n: b}) for b in (0, 1))


enable = resolve(ENABLE)
assert enable in driver, "speech_clken not found"
fixed = {enable: 0}
flops = mults = 0
bad = []
for name, (kind, ports, params) in cells.items():
    if not name.startswith(PREFIX):
        continue
    if re.match(r"DFF[SRCP]?E?$", kind):
        flops += 1
        why = []
        for reset in ("RESET", "SET", "CLEAR", "PRESET"):
            if reset in ports and value(ports[reset], fixed, {}) != 0:
                why.append(f"{reset} not 0")
        if "CE" in ports:
            if value(ports["CE"], fixed, {}) != 0:
                why.append("CE not 0")
        else:
            q = resolve(ports["Q"])
            for held in (0, 1):
                f = dict(fixed)
                f[q] = held
                if not holds(ports["D"], held, f):
                    why.append("no CE and D is not Q")
                    break
        if why:
            bad.append((name, kind, why))
    elif kind.startswith("MULT"):
        regs = [p for p, v in params.items() if p.endswith("REG") and v.endswith("1")]
        if regs:
            mults += 1
            if value(ports["CE"], fixed, {}) != 0:
                bad.append((name, kind, [f"CE not 0 ({', '.join(regs)})"]))
    elif not kind.startswith(("LUT", "MUX2", "ALU")):
        bad.append((name, kind, ["cell type not checked"]))

print(f"{flops} speech flip-flops and {mults} multipliers with registered inputs checked: "
      f"{len(bad)} can change while speech_clken is low")
for b in bad[:20]:
    print("  ", *b)
sys.exit(1 if bad or not flops or not mults else 0)
