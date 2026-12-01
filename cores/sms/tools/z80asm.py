#!/usr/bin/env python3
"""A small Z80 assembler, enough for the test ROMs of this project (no
assembler was installed). Written for this project.

    assemble(source, symbols={...}) -> (dict address->byte, symbol table)

Syntax: "label:", "name equ expr", "org expr", "db a, b, \"text\"", "dw a",
"ds count[, fill]", ";" comments, numbers as 123, $7f, %1010, 'c';
expressions use Python operators (+ - * / % & | ^ << >> ~ and parentheses),
"low x" and "high x" are written lo(x) and hi(x).
"""
import re

R8 = {"b": 0, "c": 1, "d": 2, "e": 3, "h": 4, "l": 5, "(hl)": 6, "a": 7}
RP = {"bc": 0, "de": 1, "hl": 2, "sp": 3}
RP2 = {"bc": 0, "de": 1, "hl": 2, "af": 3}
CC = {"nz": 0, "z": 1, "nc": 2, "c": 3, "po": 4, "pe": 5, "p": 6, "m": 7}
ALU = {"add": 0, "adc": 1, "sub": 2, "sbc": 3, "and": 4, "xor": 5, "or": 6, "cp": 7}
ROT = {"rlc": 0, "rrc": 1, "rl": 2, "rr": 3, "sla": 4, "sra": 5, "srl": 7}
IMPLIED = {
    "nop": [0x00], "rlca": [0x07], "rrca": [0x0F], "rla": [0x17], "rra": [0x1F],
    "daa": [0x27], "cpl": [0x2F], "scf": [0x37], "ccf": [0x3F], "halt": [0x76],
    "di": [0xF3], "ei": [0xFB], "exx": [0xD9], "neg": [0xED, 0x44],
    "retn": [0xED, 0x45], "reti": [0xED, 0x4D], "ldi": [0xED, 0xA0],
    "ldir": [0xED, 0xB0], "lddr": [0xED, 0xB8], "cpir": [0xED, 0xB1],
    "outi": [0xED, 0xA3], "otir": [0xED, 0xB3], "ini": [0xED, 0xA2],
    "inir": [0xED, 0xB2], "rrd": [0xED, 0x67], "rld": [0xED, 0x6F],
}


class AsmError(Exception):
    pass


def split_operands(text):
    out, depth, current, quote = [], 0, "", None
    for ch in text:
        if quote:
            current += ch
            if ch == quote:
                quote = None
            continue
        if ch in "\"'":
            quote = ch
        elif ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        elif ch == "," and depth == 0:
            out.append(current.strip())
            current = ""
            continue
        current += ch
    if current.strip():
        out.append(current.strip())
    return out


def strip_comment(line):
    quote = None
    for i, ch in enumerate(line):
        if quote:
            if ch == quote:
                quote = None
        elif ch in "\"'":
            # af' is not used, so a quote always opens a literal
            quote = ch
        elif ch == ";":
            return line[:i]
    return line


class Assembler:
    def __init__(self, symbols=None):
        self.symbols = dict(symbols or {})
        self.final = False
        self.pc = 0

    def value(self, expr):
        text = re.sub(r"'(.)'", lambda m: str(ord(m.group(1))), expr)
        text = re.sub(r"\$([0-9a-fA-F]+)", r"0x\1", text)
        text = re.sub(r"(?<![\w)])%([01]+)", r"0b\1", text)
        text = text.replace("$", str(self.pc)).replace("/", "//")
        names = {"lo": lambda v: v & 0xFF, "hi": lambda v: (v >> 8) & 0xFF}
        for word in set(re.findall(r"(?<![0-9])\b[A-Za-z_]\w*", text)):
            if word in names:
                continue
            if word in self.symbols:
                names[word] = self.symbols[word]
            elif not self.final:
                names[word] = 0
            else:
                raise AsmError(f"unknown symbol {word!r}")
        try:
            return int(eval(text, {"__builtins__": {}}, names))
        except AsmError:
            raise
        except Exception as exc:
            raise AsmError(f"bad expression {expr!r}: {exc}")

    def byte(self, expr):
        v = self.value(expr)
        if self.final and not -128 <= v <= 255:
            raise AsmError(f"byte out of range: {expr} = {v}")
        return v & 0xFF

    def word(self, expr):
        v = self.value(expr)
        return [v & 0xFF, (v >> 8) & 0xFF]

    def relative(self, expr):
        d = self.value(expr) - (self.pc + 2)
        if self.final and not -128 <= d <= 127:
            raise AsmError(f"relative jump too far: {expr} ({d})")
        return d & 0xFF

    @staticmethod
    def indirect(op):
        """the inside of "(...)" if the whole operand is bracketed"""
        if not (op.startswith("(") and op.endswith(")")):
            return None
        depth = 0
        for i, ch in enumerate(op):
            depth += ch == "("
            depth -= ch == ")"
            if depth == 0 and i != len(op) - 1:
                return None
        return op[1:-1].strip()

    def encode(self, op, args):
        low = [a.lower() for a in args]
        n = len(args)
        if op in IMPLIED and n == 0:
            return IMPLIED[op]
        if op == "im":
            return [0xED, [0x46, 0x56, 0x5E][self.value(args[0])]]
        if op == "ret":
            return [0xC9] if n == 0 else [0xC0 | CC[low[0]] << 3]
        if op == "rst":
            return [0xC7 | (self.value(args[0]) & 0x38)]
        if op == "ld":
            return self.load(args, low)
        if op in ("push", "pop"):
            base = 0xC5 if op == "push" else 0xC1
            if low[0] in ("ix", "iy"):
                return [0xDD if low[0] == "ix" else 0xFD, base | 0x20]
            return [base | RP2[low[0]] << 4]
        if op in ("inc", "dec"):
            if low[0] in R8:
                return [(0x04 if op == "inc" else 0x05) | R8[low[0]] << 3]
            if low[0] in RP:
                return [(0x03 if op == "inc" else 0x0B) | RP[low[0]] << 4]
        if op in ALU:
            if n == 2 and low[0] == "hl":
                code = {"add": [0x09], "adc": [0xED, 0x4A], "sbc": [0xED, 0x42]}[op]
                code[-1] |= RP[low[1]] << 4
                return code
            arg, a = (args[1], low[1]) if n == 2 else (args[0], low[0])
            if a in R8:
                return [0x80 | ALU[op] << 3 | R8[a]]
            return [0xC6 | ALU[op] << 3, self.byte(arg)]
        if op in ROT:
            return [0xCB, ROT[op] << 3 | R8[low[0]]]
        if op in ("bit", "res", "set"):
            base = {"bit": 0x40, "res": 0x80, "set": 0xC0}[op]
            return [0xCB, base | (self.value(args[0]) & 7) << 3 | R8[low[1]]]
        if op == "jp":
            if n == 1 and low[0] == "(hl)":
                return [0xE9]
            if n == 1:
                return [0xC3] + self.word(args[0])
            return [0xC2 | CC[low[0]] << 3] + self.word(args[1])
        if op == "jr":
            if n == 1:
                return [0x18, self.relative(args[0])]
            return [0x20 | CC[low[0]] << 3, self.relative(args[1])]
        if op == "djnz":
            return [0x10, self.relative(args[0])]
        if op == "call":
            if n == 1:
                return [0xCD] + self.word(args[0])
            return [0xC4 | CC[low[0]] << 3] + self.word(args[1])
        if op == "ex" and low == ["de", "hl"]:
            return [0xEB]
        if op == "out":
            if low[0] == "(c)":
                return [0xED, 0x41 | R8[low[1]] << 3]
            return [0xD3, self.byte(self.indirect(args[0]))]
        if op == "in":
            if low[1] == "(c)":
                return [0xED, 0x40 | R8[low[0]] << 3]
            return [0xDB, self.byte(self.indirect(args[1]))]
        raise AsmError(f"unknown instruction {op} {', '.join(args)}")

    def load(self, args, low):
        d, s = low
        if d in R8 and s in R8:
            if d == s == "(hl)":
                raise AsmError("ld (hl),(hl)")
            return [0x40 | R8[d] << 3 | R8[s]]
        di, si = self.indirect(args[0]), self.indirect(args[1])
        if d == "a" and si is not None:
            if si.lower() == "bc":
                return [0x0A]
            if si.lower() == "de":
                return [0x1A]
            return [0x3A] + self.word(si)
        if s == "a" and di is not None:
            if di.lower() == "bc":
                return [0x02]
            if di.lower() == "de":
                return [0x12]
            return [0x32] + self.word(di)
        if d == "i" and s == "a":
            return [0xED, 0x47]
        if d == "a" and s == "r":
            return [0xED, 0x5F]
        if d in R8:
            return [0x06 | R8[d] << 3, self.byte(args[1])]
        if d == "sp" and s == "hl":
            return [0xF9]
        if d in RP:
            if si is not None:
                if d == "hl":
                    return [0x2A] + self.word(si)
                return [0xED, 0x4B | RP[d] << 4] + self.word(si)
            return [0x01 | RP[d] << 4] + self.word(args[1])
        if di is not None and s in RP:
            if s == "hl":
                return [0x22] + self.word(di)
            return [0xED, 0x43 | RP[s] << 4] + self.word(di)
        raise AsmError(f"unknown load {args}")

    def run(self, source):
        image = {}
        for final in (False, True):
            self.final = final
            self.pc = 0
            image = {}
            for number, raw in enumerate(source.splitlines(), 1):
                try:
                    self.line(strip_comment(raw).strip(), image)
                except (AsmError, KeyError, IndexError, TypeError) as exc:
                    raise AsmError(f"line {number}: {raw.strip()}: {exc!r}")
        return image, self.symbols

    def line(self, text, image):
        m = re.match(r"^([A-Za-z_]\w*):\s*(.*)$", text)
        if m:
            self.symbols[m.group(1)] = self.pc
            text = m.group(2)
        if not text:
            return
        m = re.match(r"^([A-Za-z_]\w*)\s+equ\s+(.*)$", text, re.I)
        if m:
            self.symbols[m.group(1)] = self.value(m.group(2))
            return
        parts = text.split(None, 1)
        op = parts[0].lower()
        args = split_operands(parts[1]) if len(parts) > 1 else []
        if op == "org":
            self.pc = self.value(args[0])
            return
        if op == "db":
            code = []
            for a in args:
                if len(a) > 1 and a[0] == a[-1] == '"':
                    code += list(a[1:-1].encode("ascii"))
                else:
                    code.append(self.byte(a))
        elif op == "dw":
            code = [b for a in args for b in self.word(a)]
        elif op == "ds":
            fill = self.byte(args[1]) if len(args) > 1 else 0
            code = [fill] * self.value(args[0])
        else:
            code = self.encode(op, args)
        for b in code:
            if self.final:
                if self.pc in image:
                    raise AsmError(f"two bytes at {self.pc:#x}")
                image[self.pc] = b
            self.pc += 1


def assemble(source, symbols=None):
    return Assembler(symbols).run(source)
