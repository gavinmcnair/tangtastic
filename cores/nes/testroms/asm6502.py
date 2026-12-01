#!/usr/bin/env python3
"""A small two pass 6502 assembler, enough for this project's test cartridges.

    name = expression          constant (zero page addresses must be defined
                               this way, before they are used)
    label:                     label
    .org e   .byte e,...   .word e,...   .text "..."   .res n[,v]
    expressions: $hex %bin decimal 'c' names + - * & | ^ and unary < >
"""
import re

OPS = {
    "ADC": dict(imm=0x69, zp=0x65, zpx=0x75, abs=0x6D, absx=0x7D, absy=0x79, indx=0x61, indy=0x71),
    "AND": dict(imm=0x29, zp=0x25, zpx=0x35, abs=0x2D, absx=0x3D, absy=0x39, indx=0x21, indy=0x31),
    "ASL": dict(acc=0x0A, zp=0x06, zpx=0x16, abs=0x0E, absx=0x1E),
    "BIT": dict(zp=0x24, abs=0x2C),
    "CMP": dict(imm=0xC9, zp=0xC5, zpx=0xD5, abs=0xCD, absx=0xDD, absy=0xD9, indx=0xC1, indy=0xD1),
    "CPX": dict(imm=0xE0, zp=0xE4, abs=0xEC),
    "CPY": dict(imm=0xC0, zp=0xC4, abs=0xCC),
    "DEC": dict(zp=0xC6, zpx=0xD6, abs=0xCE, absx=0xDE),
    "EOR": dict(imm=0x49, zp=0x45, zpx=0x55, abs=0x4D, absx=0x5D, absy=0x59, indx=0x41, indy=0x51),
    "INC": dict(zp=0xE6, zpx=0xF6, abs=0xEE, absx=0xFE),
    "JMP": dict(abs=0x4C, ind=0x6C),
    "JSR": dict(abs=0x20),
    "LDA": dict(imm=0xA9, zp=0xA5, zpx=0xB5, abs=0xAD, absx=0xBD, absy=0xB9, indx=0xA1, indy=0xB1),
    "LDX": dict(imm=0xA2, zp=0xA6, zpy=0xB6, abs=0xAE, absy=0xBE),
    "LDY": dict(imm=0xA0, zp=0xA4, zpx=0xB4, abs=0xAC, absx=0xBC),
    "LSR": dict(acc=0x4A, zp=0x46, zpx=0x56, abs=0x4E, absx=0x5E),
    "ORA": dict(imm=0x09, zp=0x05, zpx=0x15, abs=0x0D, absx=0x1D, absy=0x19, indx=0x01, indy=0x11),
    "ROL": dict(acc=0x2A, zp=0x26, zpx=0x36, abs=0x2E, absx=0x3E),
    "ROR": dict(acc=0x6A, zp=0x66, zpx=0x76, abs=0x6E, absx=0x7E),
    "SBC": dict(imm=0xE9, zp=0xE5, zpx=0xF5, abs=0xED, absx=0xFD, absy=0xF9, indx=0xE1, indy=0xF1),
    "STA": dict(zp=0x85, zpx=0x95, abs=0x8D, absx=0x9D, absy=0x99, indx=0x81, indy=0x91),
    "STX": dict(zp=0x86, zpy=0x96, abs=0x8E),
    "STY": dict(zp=0x84, zpx=0x94, abs=0x8C),
}
IMPLIED = dict(BRK=0x00, CLC=0x18, CLD=0xD8, CLI=0x58, CLV=0xB8, DEX=0xCA, DEY=0x88,
               INX=0xE8, INY=0xC8, NOP=0xEA, PHA=0x48, PHP=0x08, PLA=0x68, PLP=0x28,
               RTI=0x40, RTS=0x60, SEC=0x38, SED=0xF8, SEI=0x78, TAX=0xAA, TAY=0xA8,
               TSX=0xBA, TXA=0x8A, TXS=0x9A, TYA=0x98)
BRANCH = dict(BPL=0x10, BMI=0x30, BVC=0x50, BVS=0x70, BCC=0x90, BCS=0xB0, BNE=0xD0, BEQ=0xF0)


class AsmError(Exception):
    pass


def evaluate(text, symbols, final):
    text = text.strip()
    if text.startswith("<"):
        return evaluate(text[1:], symbols, final) & 0xFF
    if text.startswith(">"):
        return evaluate(text[1:], symbols, final) >> 8 & 0xFF

    def token(m):
        t = m.group(0)
        if t.startswith("$"):
            return str(int(t[1:], 16))
        if t.startswith("%"):
            return str(int(t[1:], 2))
        if t.startswith("'"):
            return str(ord(t[1]))
        if t[0].isdigit():
            return t
        if t in symbols:
            return str(symbols[t])
        if final:
            raise AsmError(f"unknown name {t}")
        return "0"
    python = re.sub(r"\$[0-9A-Fa-f]+|%[01]+|'.'|[A-Za-z_]\w*|\d+", token, text)
    if not re.fullmatch(r"[\d\s+\-*&|^()]+", python):
        raise AsmError(f"bad expression {text!r}")
    return eval(python, {"__builtins__": {}})


def split_args(text):
    return [a for a in re.findall(r'"[^"]*"|\'.\'|[^,]+', text)]


def assemble(source, origin=0):
    """Returns {address: byte} and the symbols."""
    symbols = {}
    sizes = {}                       # line number -> instruction mode, from pass 1
    for final in (False, True):
        memory = {}
        pc = origin
        for number, raw in enumerate(source.split("\n"), 1):
            line = re.sub(r';(?=(?:[^"]*"[^"]*")*[^"]*$).*', "", raw).strip()
            try:
                m = re.match(r"^([A-Za-z_]\w*):\s*(.*)$", line)
                if m:
                    if not final and m.group(1) in symbols:
                        raise AsmError(f"label {m.group(1)} twice")
                    symbols[m.group(1)] = pc
                    line = m.group(2)
                if not line:
                    continue
                m = re.match(r"^([A-Za-z_]\w*)\s*=\s*(.+)$", line)
                if m:
                    symbols[m.group(1)] = evaluate(m.group(2), symbols, final)
                    continue
                word, _, rest = line.partition(" ")
                word, rest = word.upper(), rest.strip()
                out = None
                if word == ".ORG":
                    pc = evaluate(rest, symbols, True)
                    continue
                if word == ".BYTE":
                    out = [evaluate(a, symbols, final) & 0xFF for a in split_args(rest)]
                elif word == ".WORD":
                    out = []
                    for a in split_args(rest):
                        v = evaluate(a, symbols, final)
                        out += [v & 0xFF, v >> 8 & 0xFF]
                elif word == ".TEXT":
                    out = list(rest.strip().strip('"').encode("ascii"))
                elif word == ".RES":
                    a = split_args(rest)
                    fill = evaluate(a[1], symbols, True) if len(a) > 1 else 0
                    out = [fill] * evaluate(a[0], symbols, True)
                elif word in IMPLIED and not rest:
                    out = [IMPLIED[word]]
                elif word in BRANCH:
                    target = evaluate(rest, symbols, final)
                    offset = target - (pc + 2)
                    if final and not -128 <= offset <= 127:
                        raise AsmError(f"branch too far ({offset})")
                    out = [BRANCH[word], offset & 0xFF]
                elif word in OPS:
                    table = OPS[word]
                    compact = rest.replace(" ", "")
                    mode, expr = None, None
                    if compact in ("", "A", "a"):
                        mode = "acc"
                    elif compact.startswith("#"):
                        mode, expr = "imm", rest[1:]
                    elif re.fullmatch(r"\(.*,[Xx]\)", compact):
                        mode, expr = "indx", compact[1:-3]
                    elif re.fullmatch(r"\(.*\),[Yy]", compact):
                        mode, expr = "indy", compact[1:-3]
                    elif word == "JMP" and re.fullmatch(r"\(.*\)", compact):
                        mode, expr = "ind", compact[1:-1]
                    else:
                        index = ""
                        if re.search(r",[XxYy]$", compact):
                            index, compact = compact[-1].lower(), compact[:-2]
                        expr = compact
                        if not final:
                            names = re.findall(r"(?<![$\w])[A-Za-z_]\w*", expr)
                            known = all(n in symbols for n in names)
                            value = evaluate(expr, symbols, False)
                            zp = known and value < 0x100 and "zp" + index in table
                            sizes[number] = ("zp" if zp else "abs") + index
                        mode = sizes[number]
                    if mode not in table:
                        raise AsmError(f"{word} has no mode {mode}")
                    out = [table[mode]]
                    if mode != "acc":
                        value = evaluate(expr, symbols, final)
                        out.append(value & 0xFF)
                        if mode in ("abs", "absx", "absy", "ind"):
                            out.append(value >> 8 & 0xFF)
                else:
                    raise AsmError(f"unknown instruction {word}")
                for byte in out:
                    if final:
                        if pc in memory:
                            raise AsmError(f"address ${pc:04x} used twice")
                        memory[pc] = byte
                    pc += 1
            except AsmError as e:
                raise AsmError(f"line {number}: {e}: {raw.strip()}") from None
    return memory, symbols
