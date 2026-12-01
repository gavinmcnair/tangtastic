#!/usr/bin/env python3
"""Check asm286.py against llvm-mc: assemble a source, disassemble the bytes of
every instruction with llvm-mc (16-bit x86) and compare mnemonic and operands
with what the source line says.

  check_asm.py LLVM_MC [asm286 options] SOURCE -o OUT

Copyright (C) 2026. GPL-3.0-or-later.
"""
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asm286

SAME = [{'je', 'jz'}, {'jne', 'jnz'}, {'jb', 'jc', 'jnae'}, {'jae', 'jnc', 'jnb'}, {'ja', 'jnbe'},
        {'jbe', 'jna'}, {'jl', 'jnge'}, {'jge', 'jnl'}, {'jle', 'jng'}, {'jg', 'jnle'},
        {'shl', 'sal'}, {'jmp', 'ljmp'}, {'call', 'lcall'}, {'repe', 'repz', 'rep'},
        {'retf', 'lret'}, {'ret', 'retn'}, {'xlatb', 'xlat'}, {'iret', 'iretw'},
        {'lgdt', 'lgdtw'}, {'lidt', 'lidtw'}, {'sgdt', 'sgdtw'}, {'sidt', 'sidtw'},
        {'smsw', 'smsww'}, {'lmsw', 'lmsww'}, {'pusha', 'pushaw'}, {'popa', 'popaw'},
        {'pushf', 'pushfw'}, {'popf', 'popfw'}, {'int3', 'int 3'}, {'loope', 'loopz'},
        {'loopne', 'loopnz'}, {'cbw', 'cwde'}, {'cwd', 'cdq'}]


def same(a, b):
    return a == b or any(a in s and b in s for s in SAME)


def split_ops(s):
    return asm286.split_args(s) if s else []


def num(s):
    return int(s, 0)


def canon_dis(op):
    """llvm operand -> ('r', name) | ('m', seg, regs, disp) | ('i', value) | ('f',)"""
    op = op.strip()
    op = re.sub(r'^(byte|word|dword|fword)\s+ptr\s+', '', op)
    m = re.match(r'(?:(es|cs|ss|ds):)?\[(.*)\]$', op)
    if m:
        seg, inner = m.group(1), m.group(2)
        regs, disp = [], 0
        for sign, t in re.findall(r'([+-]?)\s*([\w]+)', inner):
            if t in ('bx', 'bp', 'si', 'di'):
                regs.append(t)
            else:
                disp += -num(t) if sign == '-' else num(t)
        return ('m', seg, tuple(sorted(regs)), disp & 0xFFFF)
    if op in asm286.R8 + asm286.R16 + asm286.SREG:
        return ('r', op)
    return ('i', num(op))


def main():
    llvm = sys.argv[1]
    asm = asm286.main(sys.argv[2:])
    entries = asm.map
    text = ''.join(','.join('0x%02x' % b for b in e[1]) + '\n' for e in entries)
    r = subprocess.run([llvm, '--disassemble', '--triple=i386-unknown-unknown-code16',
                        '--output-asm-variant=1'], input=text, capture_output=True, text=True)
    if r.stderr.strip():
        sys.exit('llvm-mc: ' + r.stderr[:2000])
    lines = [l.strip() for l in r.stdout.split('\n') if l.strip() and not l.strip().startswith('.')]
    li = 0
    bad = 0
    for pc, code, src, where, scope, mn, ops, npfx in entries:
        got = lines[li]
        li += 1
        # a long conditional jump is two instructions
        long_jcc = len(code) - npfx == 5 and mn.startswith('j') and mn != 'jmp'
        if long_jcc:
            second = lines[li]
            li += 1
        parts = got.split()
        while parts and parts[0] in ('rep', 'repe', 'repne', 'lock', 'es', 'cs', 'ss', 'ds'):
            parts = parts[1:]
            if not parts:
                got = lines[li]
                li += 1
                parts = got.split()
        g = parts[0]
        gops = split_ops(got.split(g, 1)[1].strip())
        asm.scope, asm.index, asm.unknown = scope, -1, False
        asm.pc_line = pc + npfx
        problems = []
        if long_jcc:
            inv = asm286.JCC[mn[1:]] ^ 1
            if asm286.JCC.get(g[1:]) != inv or canon_dis(gops[0]) != ('i', 3):
                problems.append('inverse jump wrong')
            t = asm.ev(ops[0].expr)
            rel = int(second.split()[1], 0)
            if second.split()[0] != 'jmp' or (pc + len(code) + rel - t) & 0xFFFF:
                problems.append('near jump wrong: ' + second)
        elif mn in ('movsb', 'movsw', 'cmpsb', 'cmpsw', 'stosb', 'stosw', 'lodsb', 'lodsw', 'scasb',
                    'scasw', 'insb', 'insw', 'outsb', 'outsw'):
            if g != mn:
                problems.append('mnemonic')
        else:
            if not same(mn, g):
                problems.append('mnemonic %s/%s' % (mn, g))
            relative = (mn.startswith('j') or mn.startswith('loop') or mn == 'call') and ops and ops[0].kind == 'imm'
            want = []
            for o in ops:
                if o.kind in ('r8', 'r16', 'sr'):
                    want.append(('r', (asm286.R8 if o.kind == 'r8' else asm286.R16 if o.kind == 'r16' else asm286.SREG)[o.reg]))
                elif o.kind == 'mem':
                    d = asm.ev(o.expr) if o.expr else 0
                    want.append(('m', o.seg, tuple(sorted(o.base)), d & 0xFFFF))
                elif o.kind == 'far':
                    want.append(('i', asm.ev(o.segexpr) & 0xFFFF))
                    want.append(('i', asm.ev(o.expr) & 0xFFFF))
                else:
                    v = asm.ev(o.expr)
                    if relative:
                        v = v - (pc + len(code))
                    want.append(('i', v))
            have = [canon_dis(x) for x in gops]
            if mn in ('shl', 'sal', 'shr', 'sar', 'rol', 'ror', 'rcl', 'rcr') and len(have) == 1:
                have.append(('i', 1))
            if mn == 'imul' and len(want) == 2 and want[1][0] == 'i':
                want.insert(1, want[0])
            if mn in ('aam', 'aad') and not have:
                have = want = []
            if mn in ('xchg', 'test') and len(have) == 2:
                # both are symmetric, and llvm may print the operands the other way round
                key = lambda x: (x[0], str(x[1:]) if x[0] != 'i' else '')
                have.sort(key=key)
                want.sort(key=key)
            if len(have) != len(want):
                problems.append('operand count')
            else:
                for w, h in zip(want, have):
                    if w[0] != h[0]:
                        problems.append('operand kind %s/%s' % (w, h))
                    elif w[0] == 'i':
                        if (w[1] - h[1]) & (0xFF if len(code) - npfx <= 2 else 0xFFFF) and (w[1] - h[1]) & 0xFFFF:
                            # a byte immediate printed signed or unsigned
                            if not (-128 <= w[1] <= 255 and not (w[1] - h[1]) & 0xFF):
                                problems.append('value %d/%d' % (w[1], h[1]))
                    elif w[0] == 'm':
                        if w[2:] != h[2:] or (w[1] != h[1] and not (h[1] is None and w[1] in ('ds', 'ss'))):
                            problems.append('memory %s/%s' % (w, h))
                    elif w != h:
                        problems.append('register %s/%s' % (w, h))
        if problems:
            bad += 1
            print('%s: %04X %s  [%s] -> "%s": %s' % (where, pc, code.hex(), src, got, '; '.join(problems)))
    if li != len(lines):
        print('llvm-mc gave %d instructions, expected %d' % (len(lines), li))
        bad += 1
    print('%d instructions checked, %d differ' % (len(entries), bad))
    sys.exit(1 if bad else 0)


if __name__ == '__main__':
    main()
