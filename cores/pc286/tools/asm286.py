#!/usr/bin/env python3
"""A small assembler for the part of NASM's syntax that this project's 286 sources use.

  asm286.py [-DNAME[=VALUE]] [-I dir] SOURCE -o OUT [-l LISTING]

Written because there is no NASM on the build Mac. It handles flat binaries (org,
bits 16, cpu 286): labels and .local labels, equ, struc/resb/resw/resd, db/dw/dd,
times, align, incbin, %include, %define (also with parameters and %+), %ifdef,
%ifndef, %if/%elif/%else/%endif, %macro with numbered parameters, and the 80286
instructions. Anything else is an error: nothing is skipped quietly.

check_asm.py compares every instruction it made with llvm-mc's disassembly of
the bytes, where llvm-mc is installed.

Copyright (C) 2026. GPL-3.0-or-later.
"""
import os
import re
import sys


class AsmError(Exception):
    pass


# ---------------------------------------------------------------- preprocessing
def strip_comment(s):
    quote = None
    for i, c in enumerate(s):
        if quote:
            if c == quote:
                quote = None
        elif c in '"\'`':
            quote = c
        elif c == ';':
            return s[:i]
    return s


IDENT = r'[A-Za-z_.@$?][\w.@$#~?]*'
STRING = r'"[^"]*"|\'[^\']*\''


def split_args(s):
    """split at commas that are not inside quotes, () or []"""
    out, depth, quote, cur = [], 0, None, ''
    for c in s:
        if quote:
            cur += c
            if c == quote:
                quote = None
            continue
        if c in '"\'':
            quote = c
        elif c in '([':
            depth += 1
        elif c in ')]':
            depth -= 1
        if c == ',' and depth == 0:
            out.append(cur.strip())
            cur = ''
        else:
            cur += c
    if cur.strip():
        out.append(cur.strip())
    return out


class Pre:
    def __init__(self, incdirs, defines):
        self.incdirs = incdirs
        self.defines = {}          # name -> (params or None, body)
        self.macros = {}           # name -> (nparams, [lines])
        for k, v in defines.items():
            self.defines[k] = (None, v)
        self.out = []              # (line, where)

    def find(self, name):
        for d in self.incdirs:
            p = os.path.join(d, name)
            if os.path.exists(p):
                return p
        raise AsmError('file not found: ' + name)

    def expand(self, s, depth=0):
        if depth > 20:
            raise AsmError('recursive %define: ' + s)
        out, i, changed = '', 0, False
        pat = re.compile(r'(%s)|(%s)' % (STRING, IDENT))
        while i < len(s):
            m = pat.search(s, i)
            if not m:
                out += s[i:]
                break
            out += s[i:m.start()]
            i = m.end()
            if m.group(1):
                out += m.group(1)
                continue
            # a number such as 0x10 or 10h: the identifier pattern starts inside it
            if m.start() > 0 and s[m.start() - 1].isdigit():
                out += m.group(2)
                continue
            name = m.group(2)
            if name not in self.defines:
                out += name
                continue
            params, body = self.defines[name]
            if params is None:
                out += body
                changed = True
                continue
            if i >= len(s) or s[i] != '(':
                out += name
                continue
            level, j = 0, i
            while True:
                if s[j] == '(':
                    level += 1
                elif s[j] == ')':
                    level -= 1
                    if level == 0:
                        break
                j += 1
            args = split_args(s[i + 1:j])
            i = j + 1
            for p, a in zip(params, args):
                body = re.sub(r'(?<![\w.])%s(?![\w])' % re.escape(p), lambda _: a, body)
            body = re.sub(r'\s*%\+\s*', '', body)
            out += body
            changed = True
        return self.expand(out, depth + 1) if changed else out

    def condition(self, text):
        t = self.expand(text)
        t = t.replace('||', ' or ').replace('&&', ' and ').replace('!=', ' __ne__ ')
        t = re.sub(r'(?<![<>=!])=(?!=)', '==', t).replace('__ne__', '!=')
        t = re.sub(r'\b0x([0-9A-Fa-f]+)\b', lambda m: str(int(m.group(1), 16)), t)
        t = re.sub(r'\b([0-9][0-9A-Fa-f]*)[hH]\b', lambda m: str(int(m.group(1), 16)), t)
        if re.search(r'[A-Za-z_]', re.sub(r'\b(or|and|not)\b', '', t)):
            raise AsmError('undefined name in %if: ' + text)
        return bool(eval(t, {'__builtins__': {}}))

    def run(self, path):
        with open(path) as f:
            lines = f.read().split('\n')
        self.feed([(l, '%s:%d' % (path, n + 1)) for n, l in enumerate(lines)])

    def feed(self, lines):
        stack = []                  # [active, any_branch_taken, parent_active]
        i = 0
        while i < len(lines):
            raw, where = lines[i]
            i += 1
            s = strip_comment(raw).rstrip()
            st = s.strip()
            active = stack[-1][0] if stack else True
            m = re.match(r'%(\w+)\s*(.*)$', st)
            if m:
                d, rest = m.group(1).lower(), m.group(2)
                if d in ('ifdef', 'ifndef', 'if'):
                    if active:
                        if d == 'if':
                            c = self.condition(rest)
                        else:
                            c = (rest.split()[0] in self.defines) == (d == 'ifdef')
                    else:
                        c = False
                    stack.append([active and c, c, active])
                    continue
                if d == 'elif':
                    top = stack[-1]
                    c = top[2] and not top[1] and self.condition(rest)
                    top[0] = c
                    top[1] = top[1] or c
                    continue
                if d == 'else':
                    top = stack[-1]
                    top[0] = top[2] and not top[1]
                    top[1] = True
                    continue
                if d == 'endif':
                    stack.pop()
                    continue
                if not active:
                    continue
                if d == 'include':
                    self.run(self.find(rest.strip().strip('"\'')))
                    continue
                if d == 'define':
                    mm = re.match(r'(%s)(\(([^)]*)\))?\s*(.*)$' % IDENT, rest)
                    name, params, body = mm.group(1), mm.group(3), mm.group(4)
                    self.defines[name] = (None if mm.group(2) is None else
                                          [p.strip() for p in params.split(',')], body)
                    continue
                if d == 'macro':
                    name, n = rest.split()
                    body = []
                    while not lines[i][0].strip().lower().startswith('%endmacro'):
                        body.append(lines[i])
                        i += 1
                    i += 1
                    self.macros[name] = (int(n), body)
                    continue
                raise AsmError('%s: unknown directive %%%s' % (where, d))
            if not active or not st:
                continue
            mm = re.match(r'(?:(%s):)?\s*(%s)\s*(.*)$' % (IDENT, IDENT), st)
            if mm and mm.group(2) in self.macros:
                label, name, rest = mm.groups()
                if label:
                    self.out.append((label + ':', where))
                n, body = self.macros[name]
                args = split_args(rest)
                if len(args) != n:
                    raise AsmError('%s: macro %s takes %d arguments' % (where, name, n))
                exp = [(re.sub(r'%(\d)', lambda q: args[int(q.group(1)) - 1], l), w)
                       for l, w in body]
                self.feed(exp)
                continue
            self.out.append((self.expand(st), where))
        if stack:
            raise AsmError('%if without %endif')


# ---------------------------------------------------------------- expressions
TOK = re.compile(r"""\s*(?:
    (?P<num>0[xX][0-9A-Fa-f_]+|0[bB][01_]+|[0-9][0-9A-Fa-f_]*[hH]\b|[0-9][0-9_]*)|
    (?P<str>'[^']*'|"[^"]*")|
    (?P<id>\$\$|\$|[A-Za-z_.@?][\w.@$#~?]*)|
    (?P<op><<|>>|//|%%|[-+*/%&|^~()])
)""", re.X)


class Expr:
    def __init__(self, text, asm):
        self.toks = []
        pos = 0
        text = text.strip()
        while pos < len(text):
            m = TOK.match(text, pos)
            if not m or m.end() == pos:
                raise AsmError('bad expression: ' + text)
            self.toks.append((m.lastgroup, m.group(m.lastgroup)))
            pos = m.end()
        self.i = 0
        self.asm = asm
        self.text = text
        if not self.toks:
            raise AsmError('empty expression')

    def peek(self):
        return self.toks[self.i][1] if self.i < len(self.toks) and self.toks[self.i][0] == 'op' else None

    def value(self):
        v = self.binary(0)
        if self.i != len(self.toks):
            raise AsmError('bad expression: ' + self.text)
        return v

    LEVELS = [('|',), ('^',), ('&',), ('<<', '>>'), ('+', '-'), ('*', '/', '%', '//', '%%')]

    def binary(self, level):
        if level == len(self.LEVELS):
            return self.unary()
        v = self.binary(level + 1)
        while self.peek() in self.LEVELS[level]:
            op = self.toks[self.i][1]
            self.i += 1
            w = self.binary(level + 1)
            if op == '|':
                v |= w
            elif op == '^':
                v ^= w
            elif op == '&':
                v &= w
            elif op == '<<':
                v <<= w
            elif op == '>>':
                v >>= w
            elif op == '+':
                v += w
            elif op == '-':
                v -= w
            elif op == '*':
                v *= w
            elif op in ('/', '//'):
                v = v // w if w else 0
            else:
                v = v % w if w else 0
        return v

    def unary(self):
        if self.i >= len(self.toks):
            raise AsmError('bad expression: ' + self.text)
        kind, t = self.toks[self.i]
        self.i += 1
        if kind == 'op':
            if t == '-':
                return -self.unary()
            if t == '+':
                return self.unary()
            if t == '~':
                return ~self.unary()
            if t == '(':
                v = self.binary(0)
                if self.peek() != ')':
                    raise AsmError('missing ): ' + self.text)
                self.i += 1
                return v
            raise AsmError('bad expression: ' + self.text)
        if kind == 'num':
            t = t.replace('_', '')
            if t[:2].lower() == '0x':
                return int(t[2:], 16)
            if t[-1] in 'hH':
                return int(t[:-1], 16)
            if t[:2].lower() == '0b':
                return int(t[2:], 2)
            return int(t, 10)
        if kind == 'str':
            return int.from_bytes(t[1:-1].encode('latin-1'), 'little')
        return self.asm.symbol(t)


# ---------------------------------------------------------------- operands
R8 = ['al', 'cl', 'dl', 'bl', 'ah', 'ch', 'dh', 'bh']
R16 = ['ax', 'cx', 'dx', 'bx', 'sp', 'bp', 'si', 'di']
SREG = ['es', 'cs', 'ss', 'ds']
SEGPFX = {'es': 0x26, 'cs': 0x2E, 'ss': 0x36, 'ds': 0x3E}
RM = {('bx', 'si'): 0, ('bx', 'di'): 1, ('bp', 'si'): 2, ('bp', 'di'): 3,
      ('si',): 4, ('di',): 5, ('bp',): 6, ('bx',): 7}


class Op:
    kind = None     # 'r8' 'r16' 'sr' 'mem' 'imm' 'far'
    reg = None
    size = None     # 1, 2, 4
    seg = None
    base = ()
    expr = None     # text of the immediate / displacement
    segexpr = None
    modifier = None  # short, near, far


def parse_op(text):
    o = Op()
    t = text.strip()
    while True:
        m = re.match(r'(byte|word|dword|short|near|far)\b\s*', t, re.I)
        if not m:
            break
        w = m.group(1).lower()
        if w in ('byte', 'word', 'dword'):
            o.size = {'byte': 1, 'word': 2, 'dword': 4}[w]
        else:
            o.modifier = w
        t = t[m.end():]
    low = t.lower()
    if low in R8:
        o.kind, o.reg, o.size = 'r8', R8.index(low), 1
        return o
    if low in R16:
        o.kind, o.reg, o.size = 'r16', R16.index(low), 2
        return o
    if low in SREG:
        o.kind, o.reg, o.size = 'sr', SREG.index(low), 2
        return o
    if t.startswith('['):
        if not t.endswith(']'):
            raise AsmError('bad memory operand: ' + text)
        inner = t[1:-1].strip()
        m = re.match(r'(es|cs|ss|ds)\s*:\s*(.*)$', inner, re.I)
        if m:
            o.seg, inner = m.group(1).lower(), m.group(2)
        # take the registers out of the sum, keep the rest as the displacement
        terms, depth, cur, sign = [], 0, '', '+'
        for c in inner:
            if c == '(':
                depth += 1
            elif c == ')':
                depth -= 1
            if c in '+-' and depth == 0 and cur.strip() and not re.search(r'[-+*/<>&|^~]\s*$', cur):
                terms.append((sign, cur.strip()))
                sign, cur = c, ''
            else:
                cur += c
        terms.append((sign, cur.strip()))
        regs, disp = [], ''
        for sign, term in terms:
            if term.lower() in ('bx', 'bp', 'si', 'di'):
                if sign != '+':
                    raise AsmError('register subtracted: ' + text)
                regs.append(term.lower())
            else:
                disp += sign + '(' + term + ')'
        regs.sort(key=lambda r: ['bx', 'bp', 'si', 'di'].index(r))
        o.kind, o.base, o.expr = 'mem', tuple(regs), disp or None
        if o.base and o.base not in RM:
            raise AsmError('bad address registers: ' + text)
        return o
    # far pointer seg:off
    depth = 0
    for i, c in enumerate(t):
        if c == '(':
            depth += 1
        elif c == ')':
            depth -= 1
        elif c == ':' and depth == 0 and "'" not in t:
            o.kind, o.segexpr, o.expr = 'far', t[:i], t[i + 1:]
            return o
    o.kind, o.expr = 'imm', t
    return o


# ---------------------------------------------------------------- the assembler
ALU = {'add': 0, 'or': 1, 'adc': 2, 'sbb': 3, 'and': 4, 'sub': 5, 'xor': 6, 'cmp': 7}
SHIFT = {'rol': 0, 'ror': 1, 'rcl': 2, 'rcr': 3, 'shl': 4, 'sal': 4, 'shr': 5, 'sar': 7}
GRP3 = {'not': 2, 'neg': 3, 'mul': 4, 'imul': 5, 'div': 6, 'idiv': 7}
JCC = {'o': 0, 'no': 1, 'b': 2, 'c': 2, 'nae': 2, 'ae': 3, 'nb': 3, 'nc': 3, 'e': 4, 'z': 4,
       'ne': 5, 'nz': 5, 'be': 6, 'na': 6, 'a': 7, 'nbe': 7, 's': 8, 'ns': 9, 'p': 10,
       'pe': 10, 'np': 11, 'po': 11, 'l': 12, 'nge': 12, 'ge': 13, 'nl': 13, 'le': 14,
       'ng': 14, 'g': 15, 'nle': 15}
SIMPLE = {'nop': [0x90], 'cbw': [0x98], 'cwd': [0x99], 'wait': [0x9B], 'pushf': [0x9C],
          'popf': [0x9D], 'sahf': [0x9E], 'lahf': [0x9F], 'movsb': [0xA4], 'movsw': [0xA5],
          'cmpsb': [0xA6], 'cmpsw': [0xA7], 'stosb': [0xAA], 'stosw': [0xAB], 'lodsb': [0xAC],
          'lodsw': [0xAD], 'scasb': [0xAE], 'scasw': [0xAF], 'insb': [0x6C], 'insw': [0x6D],
          'outsb': [0x6E], 'outsw': [0x6F], 'pusha': [0x60], 'popa': [0x61], 'iret': [0xCF],
          'into': [0xCE], 'int3': [0xCC], 'xlatb': [0xD7], 'xlat': [0xD7], 'hlt': [0xF4],
          'cmc': [0xF5], 'clc': [0xF8], 'stc': [0xF9], 'cli': [0xFA], 'sti': [0xFB],
          'cld': [0xFC], 'std': [0xFD], 'leave': [0xC9], 'clts': [0x0F, 0x06],
          'daa': [0x27], 'das': [0x2F], 'aaa': [0x37], 'aas': [0x3F]}
PREFIX = {'rep': 0xF3, 'repe': 0xF3, 'repz': 0xF3, 'repne': 0xF2, 'repnz': 0xF2, 'lock': 0xF0}
SYS = {'sldt': (0, 0), 'str': (0, 1), 'lldt': (0, 2), 'ltr': (0, 3), 'verr': (0, 4), 'verw': (0, 5),
       'sgdt': (1, 0), 'sidt': (1, 1), 'lgdt': (1, 2), 'lidt': (1, 3), 'smsw': (1, 4), 'lmsw': (1, 6)}


class Asm:
    def __init__(self, lines, incdirs):
        self.lines = lines
        self.incdirs = incdirs
        self.syms = {}
        self.prev = {}
        self.wide = set()       # lines that need the long form (never shrinks again)
        self.final = False

    def symbol(self, name):
        if name == '$':
            return self.pc_line
        if name == '$$':
            return self.section_start
        if name.startswith('.') and not name.startswith('..'):
            name = self.scope + name
        if name in self.syms:
            return self.syms[name]
        if name in self.prev:
            return self.prev[name]
        if self.final:
            raise AsmError('undefined symbol: ' + name)
        self.unknown = True
        return 0

    def ev(self, text):
        return Expr(text, self).value()

    def define(self, name, value):
        if name in self.syms:
            raise AsmError('symbol defined twice: ' + name)
        self.syms[name] = value

    # ---- encoding helpers
    @staticmethod
    def le16(v):
        return [v & 0xFF, (v >> 8) & 0xFF]

    def check(self, v, size):
        if self.final and not (-(1 << (8 * size - 1)) <= v < (1 << (8 * size))):
            raise AsmError('value %d does not fit %d byte(s)' % (v, size))

    def imm(self, v, size):
        self.check(v, size)
        return [(v >> (8 * i)) & 0xFF for i in range(size)]

    def short_signed(self, v, key):
        """may this 16-bit value be a sign-extended byte? (once wide, always wide)"""
        v &= 0xFFFF
        fits = v < 0x80 or v >= 0xFF80
        if self.unknown_now:
            fits = True
        if not fits:
            self.wide.add(key)
        return key not in self.wide

    def modrm(self, reg, o):
        """bytes (segment prefix, modrm and displacement) for operand o"""
        if o.kind in ('r8', 'r16'):
            return [], [0xC0 | reg << 3 | o.reg]
        if o.kind != 'mem':
            raise AsmError('register or memory operand needed')
        pfx = [SEGPFX[o.seg]] if o.seg else []
        self.unknown = False
        disp = self.ev(o.expr) if o.expr else 0
        unk = self.unknown
        self.check(disp, 2)
        if not o.base:
            return pfx, [reg << 3 | 6] + self.le16(disp)
        rm = RM[o.base]
        d = disp & 0xFFFF
        key = ('disp', self.index)
        if o.expr is None and o.base != ('bp',):
            return pfx, [reg << 3 | rm]
        if d == 0 and o.base != ('bp',) and not unk and key not in self.wide:
            mod = 0
        elif (d < 0x80 or d >= 0xFF80 or unk) and key not in self.wide:
            mod = 1
        else:
            mod = 2
            self.wide.add(key)
        b = [mod << 6 | reg << 3 | rm]
        if mod == 1:
            b.append(d & 0xFF)
        elif mod == 2:
            b += self.le16(d)
        return pfx, b

    def rm_ins(self, opcode, reg, o, tail=()):
        pfx, m = self.modrm(reg, o)
        return pfx + list(opcode) + m + list(tail)

    def value_of(self, o):
        self.unknown = False
        v = self.ev(o.expr)
        self.unknown_now = self.unknown
        return v

    def rel8(self, target, length):
        d = ((target - (self.pc_line + length) + 0x8000) & 0xFFFF) - 0x8000
        if self.final and not -128 <= d <= 127:
            raise AsmError('short jump out of range (%d)' % d)
        return d & 0xFF

    def encode(self, mn, ops):
        self.unknown_now = False
        n = len(ops)
        a = ops[0] if n > 0 else None
        b = ops[1] if n > 1 else None

        def need(count):
            if n != count:
                raise AsmError('%s takes %d operands' % (mn, count))

        def width():
            sizes = {o.size for o in (a, b) if o is not None and o.size and o.kind in ('r8', 'r16', 'sr')}
            if not sizes:
                sizes = {o.size for o in (a, b) if o is not None and o.size}
            if len(sizes) != 1:
                raise AsmError('operand size not clear')
            w = sizes.pop()
            for o in (a, b):
                if o is not None and o.size and o.size != w:
                    raise AsmError('operand sizes differ')
            return w

        if mn in SIMPLE:
            need(0)
            return list(SIMPLE[mn])
        if mn == 'mov':
            need(2)
            if a.kind == 'sr':
                if b.size == 1:
                    raise AsmError('byte to segment register')
                return self.rm_ins([0x8E], a.reg, b)
            if b.kind == 'sr':
                if a.size == 1:
                    raise AsmError('segment register to byte')
                return self.rm_ins([0x8C], b.reg, a)
            w = width()
            wb = 1 if w == 2 else 0
            if b.kind == 'imm':
                v = self.value_of(b)
                if a.kind in ('r8', 'r16'):
                    return [(0xB8 if wb else 0xB0) + a.reg] + self.imm(v, w)
                return self.rm_ins([0xC6 + wb], 0, a, self.imm(v, w))
            if a.kind in ('r8', 'r16') and a.reg == 0 and b.kind == 'mem' and not b.base:
                v = self.ev(b.expr)
                return ([SEGPFX[b.seg]] if b.seg else []) + [0xA0 + wb] + self.le16(v)
            if b.kind in ('r8', 'r16') and b.reg == 0 and a.kind == 'mem' and not a.base:
                v = self.ev(a.expr)
                return ([SEGPFX[a.seg]] if a.seg else []) + [0xA2 + wb] + self.le16(v)
            if b.kind in ('r8', 'r16'):
                return self.rm_ins([0x88 + wb], b.reg, a)
            if a.kind in ('r8', 'r16') and b.kind == 'mem':
                return self.rm_ins([0x8A + wb], a.reg, b)
            raise AsmError('bad mov')
        if mn in ALU:
            need(2)
            g = ALU[mn]
            w = width()
            wb = 1 if w == 2 else 0
            if b.kind == 'imm':
                v = self.value_of(b)
                acc = a.kind in ('r8', 'r16') and a.reg == 0
                if w == 1:
                    if acc:
                        return [g * 8 + 4] + self.imm(v, 1)
                    return self.rm_ins([0x80], g, a, self.imm(v, 1))
                self.check(v, 2)
                if self.short_signed(v, ('imm', self.index)):
                    return self.rm_ins([0x83], g, a, [v & 0xFF])
                if acc:
                    return [g * 8 + 5] + self.le16(v)
                return self.rm_ins([0x81], g, a, self.le16(v))
            if b.kind in ('r8', 'r16'):
                return self.rm_ins([g * 8 + wb], b.reg, a)
            if a.kind in ('r8', 'r16') and b.kind == 'mem':
                return self.rm_ins([g * 8 + 2 + wb], a.reg, b)
            raise AsmError('bad operands')
        if mn == 'test':
            need(2)
            w = width()
            wb = 1 if w == 2 else 0
            if b.kind == 'imm':
                v = self.value_of(b)
                if a.kind in ('r8', 'r16') and a.reg == 0:
                    return [0xA8 + wb] + self.imm(v, w)
                return self.rm_ins([0xF6 + wb], 0, a, self.imm(v, w))
            if b.kind in ('r8', 'r16'):
                return self.rm_ins([0x84 + wb], b.reg, a)
            if a.kind in ('r8', 'r16'):
                return self.rm_ins([0x84 + wb], a.reg, b)
            raise AsmError('bad test')
        if mn == 'xchg':
            need(2)
            w = width()
            wb = 1 if w == 2 else 0
            if w == 2 and a.kind == b.kind == 'r16' and (a.reg == 0 or b.reg == 0):
                return [0x90 + (a.reg or b.reg)]
            if b.kind in ('r8', 'r16'):
                return self.rm_ins([0x86 + wb], b.reg, a)
            if a.kind in ('r8', 'r16'):
                return self.rm_ins([0x86 + wb], a.reg, b)
            raise AsmError('bad xchg')
        if mn in ('inc', 'dec'):
            need(1)
            g = 0 if mn == 'inc' else 1
            if a.kind == 'r16':
                return [0x40 + 8 * g + a.reg]
            if not a.size:
                raise AsmError('operand size not clear')
            return self.rm_ins([0xFE + (a.size == 2)], g, a)
        if mn == 'imul' and n >= 2:
            if a.kind != 'r16':
                raise AsmError('bad imul')
            src, k = (a, b) if n == 2 else (b, ops[2])
            v = self.value_of(k)
            if self.short_signed(v, ('imm', self.index)):
                return self.rm_ins([0x6B], a.reg, src, [v & 0xFF])
            return self.rm_ins([0x69], a.reg, src, self.le16(v))
        if mn in GRP3:
            need(1)
            if not a.size:
                raise AsmError('operand size not clear')
            return self.rm_ins([0xF6 + (a.size == 2)], GRP3[mn], a)
        if mn in SHIFT:
            need(2)
            if not a.size:
                raise AsmError('operand size not clear')
            wb = 1 if a.size == 2 else 0
            g = SHIFT[mn]
            if b.kind == 'r8' and b.reg == 1:
                return self.rm_ins([0xD2 + wb], g, a)
            v = self.value_of(b)
            if v == 1 and not self.unknown_now:
                return self.rm_ins([0xD0 + wb], g, a)
            return self.rm_ins([0xC0 + wb], g, a, self.imm(v, 1))
        if mn == 'push':
            need(1)
            if a.kind == 'r16':
                return [0x50 + a.reg]
            if a.kind == 'sr':
                return [0x06 + 8 * a.reg]
            if a.kind == 'mem':
                if a.size != 2:
                    raise AsmError('push needs a word operand')
                return self.rm_ins([0xFF], 6, a)
            v = self.value_of(a)
            if a.size != 2 and self.short_signed(v, ('imm', self.index)):
                return [0x6A, v & 0xFF]
            return [0x68] + self.imm(v, 2)
        if mn == 'pop':
            need(1)
            if a.kind == 'r16':
                return [0x58 + a.reg]
            if a.kind == 'sr':
                if a.reg == 1:
                    raise AsmError('pop cs')
                return [0x07 + 8 * a.reg]
            if a.size != 2:
                raise AsmError('pop needs a word operand')
            return self.rm_ins([0x8F], 0, a)
        if mn in ('lea', 'les', 'lds'):
            need(2)
            if a.kind != 'r16' or b.kind != 'mem':
                raise AsmError('bad ' + mn)
            return self.rm_ins([{'lea': 0x8D, 'les': 0xC4, 'lds': 0xC5}[mn]], a.reg, b)
        if mn in ('in', 'out'):
            need(2)
            acc, port = (a, b) if mn == 'in' else (b, a)
            if acc.kind not in ('r8', 'r16') or acc.reg != 0:
                raise AsmError('in/out use al or ax')
            wb = 1 if acc.size == 2 else 0
            base = 0xE4 if mn == 'in' else 0xE6
            if port.kind == 'r16' and port.reg == 2:
                return [base + 8 + wb]
            v = self.value_of(port)
            if self.final and not 0 <= v <= 255:
                raise AsmError('port number too large')
            return [base + wb, v & 0xFF]
        if mn == 'int':
            need(1)
            v = self.value_of(a)
            return [0xCD, v & 0xFF]
        if mn in ('aam', 'aad'):
            v = self.value_of(a) if n else 10
            return [0xD4 if mn == 'aam' else 0xD5, v & 0xFF]
        if mn in ('ret', 'retn', 'retf'):
            far = mn == 'retf'
            if n:
                v = self.value_of(a)
                return [0xCA if far else 0xC2] + self.imm(v, 2)
            return [0xCB if far else 0xC3]
        if mn == 'enter':
            need(2)
            return [0xC8] + self.imm(self.value_of(a), 2) + self.imm(self.value_of(b), 1)
        if mn in ('jmp', 'call'):
            need(1)
            call = mn == 'call'
            if a.kind == 'far':
                s = self.ev(a.segexpr)
                off = self.ev(a.expr)
                return [0x9A if call else 0xEA] + self.le16(off) + self.le16(s)
            if a.kind in ('r16', 'mem'):
                if a.modifier == 'far' or a.size == 4:
                    return self.rm_ins([0xFF], 3 if call else 5, a)
                return self.rm_ins([0xFF], 2 if call else 4, a)
            t = self.value_of(a)
            if call:
                return [0xE8] + self.le16(t - (self.pc_line + 3))
            key = ('jmp', self.index)
            if a.modifier != 'near' and key not in self.wide:
                d = ((t - (self.pc_line + 2) + 0x8000) & 0xFFFF) - 0x8000
                if self.unknown_now or -128 <= d <= 127 or a.modifier == 'short':
                    return [0xEB, self.rel8(t, 2)]
                self.wide.add(key)
            return [0xE9] + self.le16(t - (self.pc_line + 3))
        if mn.startswith('j') and mn[1:] in JCC:
            need(1)
            t = self.value_of(a)
            key = ('jcc', self.index)
            d = ((t - (self.pc_line + 2) + 0x8000) & 0xFFFF) - 0x8000
            if key not in self.wide and (self.unknown_now or -128 <= d <= 127 or a.modifier == 'short'):
                return [0x70 + JCC[mn[1:]], self.rel8(t, 2)]
            # a 286 has no long conditional jump: as NASM, the opposite one over a near jmp
            self.wide.add(key)
            return [0x70 + (JCC[mn[1:]] ^ 1), 3, 0xE9] + self.le16(t - (self.pc_line + 5))
        if mn in ('loop', 'loope', 'loopz', 'loopne', 'loopnz', 'jcxz'):
            need(1)
            t = self.value_of(a)
            code = {'loop': 0xE2, 'loope': 0xE1, 'loopz': 0xE1, 'loopne': 0xE0, 'loopnz': 0xE0,
                    'jcxz': 0xE3}[mn]
            return [code, self.rel8(t, 2)]
        if mn in SYS:
            need(1)
            grp, r = SYS[mn]
            return self.rm_ins([0x0F, grp], r, a)
        if mn in ('lar', 'lsl'):
            need(2)
            return self.rm_ins([0x0F, 2 if mn == 'lar' else 3], a.reg, b)
        if mn == 'arpl':
            need(2)
            return self.rm_ins([0x63], b.reg, a)
        raise AsmError('unknown instruction: ' + mn)

    # ---- one pass
    def one_pass(self):
        self.prev = self.syms
        self.syms = {}
        self.scope = ''
        out = bytearray()
        self.map = []
        origin = 0
        self.section_start = 0
        pc = 0
        struct = None
        for self.index, (line, where) in enumerate(self.lines):
            try:
                s = line.strip()
                self.pc_line = pc
                # label
                m = re.match(r'(%s)\s*:(?!:)\s*(.*)$' % IDENT, s)
                label = None
                if m and m.group(1).lower() not in SEGPFX:
                    label, s = m.group(1), m.group(2)
                else:
                    m = re.match(r'(%s)\s+(equ|db|dw|dd|resb|resw|resd|times)\b\s*(.*)$' % IDENT, s, re.I)
                    if m and m.group(1).lower() not in ('times', 'db', 'dw', 'dd'):
                        label, s = m.group(1), (m.group(2) + ' ' + m.group(3))
                word = s.split(None, 1)[0].lower() if s else ''
                rest = s.split(None, 1)[1] if len(s.split(None, 1)) > 1 else ''
                if word == 'equ':
                    name = label if not label.startswith('.') else self.scope + label
                    self.unknown = False
                    v = self.ev(rest)
                    self.define(name, v)
                    continue
                if label:
                    if struct:
                        if label.startswith('.'):
                            self.define(struct[0] + label, struct[1])
                        else:
                            self.define(label, struct[1])
                    elif label.startswith('.'):
                        self.define(self.scope + label, pc)
                    else:
                        self.scope = label
                        self.define(label, pc)
                if not s:
                    continue
                if word in ('bits', 'cpu', 'section'):
                    if word == 'bits' and rest.strip() != '16':
                        raise AsmError('only bits 16')
                    if word == 'section':
                        raise AsmError('sections are not supported')
                    continue
                if word == 'org':
                    if out:
                        raise AsmError('org after code')
                    origin = pc = self.ev(rest)
                    self.section_start = origin
                    continue
                if word == 'struc':
                    struct = [rest.strip(), 0]
                    self.define(rest.strip(), 0)
                    continue
                if word == 'endstruc':
                    self.define(struct[0] + '_size', struct[1])
                    struct = None
                    continue
                if word in ('resb', 'resw', 'resd'):
                    k = self.ev(rest) * {'resb': 1, 'resw': 2, 'resd': 4}[word]
                    if struct:
                        struct[1] += k
                    else:
                        out += bytes(k)
                        pc += k
                    continue
                count = 1
                if word == 'times':
                    # the count is the longest start of the rest that is followed by a statement
                    mm = re.search(r'\s(db|dw|dd|nop|movsb|stosb)\b', rest)
                    if not mm:
                        raise AsmError('times: statement not recognised')
                    self.unknown = False
                    count = self.ev(rest[:mm.start()])
                    if count < 0:
                        if self.final:
                            raise AsmError('times count is negative (%d): too much before this place' % count)
                        count = 0
                    s = rest[mm.start():].strip()
                    word = s.split(None, 1)[0].lower()
                    rest = s.split(None, 1)[1] if len(s.split(None, 1)) > 1 else ''
                if word in ('db', 'dw', 'dd'):
                    size = {'db': 1, 'dw': 2, 'dd': 4}[word]
                    data = bytearray()
                    for _ in range(count):
                        for item in split_args(rest):
                            if len(item) >= 2 and item[0] in '"\'' and item[-1] == item[0] and item.count(item[0]) == 2:
                                raw = item[1:-1].encode('latin-1')
                                data += raw + bytes((-len(raw)) % size)
                            else:
                                data += bytes(self.imm(self.ev(item), size))
                            self.pc_line = pc + len(data)
                    out += data
                    pc += len(data)
                    continue
                if word == 'align':
                    k = self.ev(rest)
                    pad = (-pc) % k
                    out += b'\x90' * pad
                    pc += pad
                    continue
                if word == 'incbin':
                    args = split_args(rest)
                    name = args[0].strip('"\'')
                    for d in self.incdirs:
                        if os.path.exists(os.path.join(d, name)):
                            name = os.path.join(d, name)
                            break
                    with open(name, 'rb') as f:
                        data = f.read()
                    start = self.ev(args[1]) if len(args) > 1 else 0
                    data = data[start:start + self.ev(args[2])] if len(args) > 2 else data[start:]
                    out += data
                    pc += len(data)
                    continue
                # an instruction, possibly after prefixes
                for _ in range(count):
                    self.pc_line = pc
                    pfx = []
                    mn, operands = word, rest
                    while mn in PREFIX or mn in SEGPFX:
                        pfx.append(PREFIX.get(mn, SEGPFX.get(mn)))
                        parts = operands.split(None, 1)
                        mn = parts[0].lower()
                        operands = parts[1] if len(parts) > 1 else ''
                    ops = [parse_op(x) for x in split_args(operands)]
                    self.pc_line = pc + len(pfx)
                    code = self.encode(mn, ops)
                    code = pfx + code
                    self.map.append((pc, bytes(code), s, where, self.scope, mn, ops, len(pfx)))
                    out += bytes(code)
                    pc += len(code)
            except AsmError as e:
                raise AsmError('%s: %s\n    %s' % (where, e, line))
            except Exception as e:
                raise AsmError('%s: %r\n    %s' % (where, e, line))
        return bytes(out), origin

    def assemble(self):
        last = None
        for n in range(60):
            out, origin = self.one_pass()
            state = (out, dict(self.syms))
            if state == last:
                break
            last = state
        else:
            raise AsmError('sizes do not settle')
        self.final = True
        out2, origin = self.one_pass()
        if out2 != out:
            raise AsmError('the final pass differs')
        return out2


def main(argv):
    defines, incdirs, src, outname, listing = {}, ['.'], None, None, None
    i = 0
    while i < len(argv):
        a = argv[i]
        if a.startswith('-D'):
            k, _, v = a[2:].partition('=')
            defines[k] = v or '1'
        elif a == '-I':
            i += 1
            incdirs.append(argv[i])
        elif a == '-o':
            i += 1
            outname = argv[i]
        elif a == '-l':
            i += 1
            listing = argv[i]
        else:
            src = a
        i += 1
    if not src or not outname:
        sys.exit(__doc__)
    try:
        pre = Pre(incdirs, defines)
        pre.run(src)
        asm = Asm(pre.out, incdirs)
        out = asm.assemble()
    except AsmError as e:
        sys.exit('asm286: ' + str(e))
    with open(outname, 'wb') as f:
        f.write(out)
    if listing:
        with open(listing, 'w') as f:
            for name, v in sorted(asm.syms.items(), key=lambda kv: kv[1]):
                f.write('%06X %s\n' % (v & 0xFFFFFF, name))
            f.write('\n')
            for pc, code, text, *_ in asm.map:
                f.write('%04X  %-16s %s\n' % (pc, code.hex(), text))
    return asm


if __name__ == '__main__':
    main(sys.argv[1:])
