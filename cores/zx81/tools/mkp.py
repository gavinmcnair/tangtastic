#!/usr/bin/env python3
"""Makes ZX81 .p files from BASIC text, for the tests and for deploy/disk.

    mkp.py program.bas out.p

A .p file is the memory a SAVE writes: everything from 4009h (VERSN) up to the
byte before E_LINE: the system variables, the program, the display file and the
variables. The program starts by itself when loaded.

Source: one line per BASIC line, "10 PRINT AT 1,2;"HI"". Keywords are written
in capitals as on the machine. `{ab}` puts the bytes in hex (graphics), and a
line "REM <hex bytes>" with REMHEX is raw machine code.
"""
import math
import sys

CHARS = {' ': 0x00, '"': 0x0B, '£': 0x0C, '$': 0x0D, ':': 0x0E, '?': 0x0F,
         '(': 0x10, ')': 0x11, '>': 0x12, '<': 0x13, '=': 0x14, '+': 0x15,
         '-': 0x16, '*': 0x17, '/': 0x18, ';': 0x19, ',': 0x1A, '.': 0x1B}
CHARS.update({str(d): 0x1C + d for d in range(10)})
CHARS.update({chr(65 + i): 0x26 + i for i in range(26)})

TOKENS = {
    'RND': 0x40, 'INKEY$': 0x41, 'PI': 0x42,
    'AT': 0xC1, 'TAB': 0xC2, 'CODE': 0xC4, 'VAL': 0xC5, 'LEN': 0xC6,
    'SIN': 0xC7, 'COS': 0xC8, 'TAN': 0xC9, 'INT': 0xCF, 'SQR': 0xD0,
    'SGN': 0xD1, 'ABS': 0xD2, 'PEEK': 0xD3, 'USR': 0xD4, 'STR$': 0xD5,
    'CHR$': 0xD6, 'NOT': 0xD7, '**': 0xD8, 'OR': 0xD9, 'AND': 0xDA,
    '<=': 0xDB, '>=': 0xDC, '<>': 0xDD, 'THEN': 0xDE, 'TO': 0xDF,
    'STEP': 0xE0, 'LPRINT': 0xE1, 'LLIST': 0xE2, 'STOP': 0xE3, 'SLOW': 0xE4,
    'FAST': 0xE5, 'NEW': 0xE6, 'SCROLL': 0xE7, 'CONT': 0xE8, 'DIM': 0xE9,
    'REM': 0xEA, 'FOR': 0xEB, 'GOTO': 0xEC, 'GOSUB': 0xED, 'INPUT': 0xEE,
    'LOAD': 0xEF, 'LIST': 0xF0, 'LET': 0xF1, 'PAUSE': 0xF2, 'NEXT': 0xF3,
    'POKE': 0xF4, 'PRINT': 0xF5, 'PLOT': 0xF6, 'RUN': 0xF7, 'SAVE': 0xF8,
    'RAND': 0xF9, 'IF': 0xFA, 'CLS': 0xFB, 'UNPLOT': 0xFC, 'CLEAR': 0xFD,
    'RETURN': 0xFE, 'COPY': 0xFF,
}
ORDER = sorted(TOKENS, key=len, reverse=True)


def zxfloat(x):
    """The 5 byte form that follows every number in a program line."""
    if x == 0:
        return bytes(5)
    m, e = math.frexp(abs(x))           # 0.5 <= m < 1
    mant = int(round(m * (1 << 32)))
    if mant == 1 << 32:
        mant >>= 1
        e += 1
    b = bytearray(mant.to_bytes(4, 'big'))
    b[0] &= 0x7F
    if x < 0:
        b[0] |= 0x80
    return bytes([128 + e]) + bytes(b)


def tokenise(text):
    out = bytearray()
    i = 0
    quoted = False
    rem = False
    name = False                       # inside a variable name
    while i < len(text):
        c = text[i]
        if c == '{':
            j = text.index('}', i)
            out += bytes.fromhex(text[i + 1:j])
            i = j + 1
            continue
        if c == '"':
            quoted = not quoted
            out.append(CHARS['"'])
            i += 1
            name = False
            continue
        if not quoted and not rem:
            for t in ORDER:
                if text.startswith(t, i):
                    out.append(TOKENS[t])
                    i += len(t)
                    rem = t == 'REM'
                    name = False
                    break
            else:
                if c == ' ':
                    i += 1
                    continue
                if (c.isdigit() or c == '.') and not name:
                    j = i
                    while j < len(text) and (text[j].isdigit() or text[j] == '.'):
                        j += 1
                    digits = text[i:j]
                    out += bytes(CHARS[d] for d in digits)
                    out.append(0x7E)
                    out += zxfloat(float(digits))
                    i = j
                    continue
                out.append(CHARS[c])
                name = c.isalpha() or (name and c.isdigit())
                i += 1
            continue
        out.append(CHARS[c])
        i += 1
    return bytes(out)


def program(source):
    prog = bytearray()
    last = 0
    for raw in source.splitlines():
        line = raw.strip()
        if not line or line.startswith('#'):
            continue
        number, _, body = line.partition(' ')
        n = int(number)
        if not last < n < 10000:
            sys.exit("line numbers must rise: %s" % raw)
        last = n
        if body.startswith('REMHEX '):
            code = bytes([TOKENS['REM']]) + bytes.fromhex(body[7:]) + b'\x76'
        else:
            code = tokenise(body) + b'\x76'
        prog += n.to_bytes(2, 'big') + len(code).to_bytes(2, 'little') + code
    return bytes(prog)


def p_file(source, autorun=True, collapsed=False, variables=b''):
    """collapsed: the 25 byte display file of a machine with less than 3.25K."""
    prog = program(source)
    d_file = 0x407D + len(prog)
    display = b'\x76' + ((b'' if collapsed else bytes(32)) + b'\x76') * 24
    v_addr = d_file + len(display)
    variables += b'\x80'
    e_line = v_addr + len(variables)

    sv = bytearray(0x407D - 0x4009)

    def word(addr, value):
        sv[addr - 0x4009:addr - 0x4009 + 2] = value.to_bytes(2, 'little')

    def byte(addr, value):
        sv[addr - 0x4009] = value

    word(0x400A, 0)                       # E_PPC
    word(0x400C, d_file)
    word(0x400E, d_file + 1)              # DF_CC
    word(0x4010, v_addr)                  # VARS
    word(0x4014, e_line)
    word(0x4016, e_line + 4)              # CH_ADD
    word(0x401A, e_line + 5)              # STKBOT
    word(0x401C, e_line + 5)              # STKEND
    word(0x401F, 0x405D)                  # MEM
    byte(0x4022, 2)                       # DF_SZ
    word(0x4025, 0xFFFF)                  # LAST_K
    byte(0x4027, 0xFF)                    # DB_ST
    byte(0x4028, 55)                      # MARGIN
    word(0x4029, 0x407D if autorun else d_file)   # NXTLIN
    word(0x4030, 0x0C8D)                  # T_ADDR
    byte(0x4038, 0xBC)                    # PR_CC
    word(0x4039, 0x1821)                  # S_POSN
    byte(0x403B, 0x40)                    # CDFLAG
    sv[0x403C - 0x4009 + 32] = 0x76       # PRBUFF
    return bytes(sv) + prog + display + variables


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    data = p_file(open(sys.argv[1], encoding='utf-8').read())
    open(sys.argv[2], 'wb').write(data)
    print("%s: %d bytes" % (sys.argv[2], len(data)))
