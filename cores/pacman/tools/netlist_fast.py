#!/usr/bin/env python3
"""Rewrites Gowin's simulation netlist (.vo, one module instance per LUT and
flip-flop) as plain assigns and always blocks. Block RAM and DSP primitives are
kept as instances, and their models are copied out of the installed
simlib/gw2a/prim_sim.v into a second file.

Taken from zx81/tools/netlist_fast.py of this project and extended.

    netlist_fast.py in.vo out.v new_module_name prims.v
"""
import collections
import os
import re
import sys

PRIM_SIM = os.environ.get('GOWIN_PRIM_SIM', '/Applications/GowinIDE.app/Contents/'
                          'Resources/Gowin_EDA/IDE/simlib/gw2a/prim_sim.v')
KEEP = {'SDPB', 'SDPX9B', 'DPB', 'DPX9B', 'SP', 'SPX9', 'pROMX9', 'MULT18X18',
        'MULT9X9', 'MULTALU18X18', 'MULTADDALU18X18', 'PADD18', 'ALU54D'}

PRIM = re.compile(r'^(?!module|endmodule|defparam|wire|input|output|inout|assign)'
                  r'([A-Za-z]\w*)\s+(\\\S+\s|\w+)\s*\($')

ALU_S = {0: '({0}) ^ ({1})', 1: '({0}) ^ ~({1})',
         2: '({2}) ? ({0}) ^ ({1}) : ({0}) ^ ~({1})', 3: '({0}) ^ ~({1})',
         4: '({0}) ^ ~({1})', 5: '~({0}) ^ ({1})', 6: '({0})', 7: '~({0})',
         8: '({2}) ? ({0}) : ~({0})', 9: '({0}) & ({1})'}
ALU_C = {0: '({0})', 1: '({0})', 2: '({0})', 3: "1'b1", 4: '({0})',
         5: '({1})', 6: "1'b0", 7: "1'b1", 8: '({0})', 9: '({0}) & ({1})'}


def main(src, dst, name, prims):
    lines = open(src, encoding='latin-1').read().splitlines()
    head, instances, params = [], [], collections.defaultdict(dict)
    i = 0
    seen_instance = False
    while i < len(lines):
        line = lines[i]
        m = PRIM.match(line.strip())
        if m:
            seen_instance = True
            kind, inst = m.group(1), m.group(2).strip()
            ports = {}
            i += 1
            body = []
            while True:
                body.append(lines[i].strip())
                if lines[i].rstrip().endswith(');'):
                    break
                i += 1
            text = ' '.join(body)[:-2].strip()
            for pm in re.finditer(r'\.(\w+)\(((?:[^()]|\([^()]*\))*)\)', text):
                ports[pm.group(1)] = pm.group(2).strip() + ' '
            instances.append((kind, inst, ports, text))
        elif line.startswith('defparam'):
            d = re.match(r'defparam\s+(\\\S+|\w+)\s*\.(\w+)\s*=\s*(.*?);', line)
            if not d:
                sys.exit('defparam not understood: ' + line)
            params[d.group(1).strip()][d.group(2)] = d.group(3).strip()
        elif line.startswith('endmodule'):
            break
        elif not seen_instance:
            head.append(line)
        elif line.strip():
            sys.exit('line not understood: ' + line)
        i += 1

    out = []
    for line in head:
        if line.startswith('`timescale'):
            continue
        out.append(re.sub(r'^module\s+\w+', 'module ' + name, line))
    clocked = collections.defaultdict(list)     # clock -> statements
    grouped = collections.defaultdict(list)     # (clock, reset, ce)
    asynchronous = collections.defaultdict(list)
    n = 0
    counts = collections.Counter()
    kept = set()
    for kind, inst, p, text in instances:
        n += 1
        counts[kind] += 1
        par = params.get(inst, {})
        if kind in KEEP:
            kept.add(kind)
            out.append('%s u%d (%s);' % (kind, n, text))
            for key, value in par.items():
                out.append('defparam u%d.%s = %s;' % (n, key, value))
        elif kind.startswith('LUT'):
            width = int(kind[3])
            init = par.get('INIT', "%d'h0" % (1 << width))
            index = ', '.join(p['I%d' % k] for k in range(width - 1, -1, -1))
            out.append('localparam [%d:0] L%d = %s;' % ((1 << width) - 1, n, init))
            out.append('assign %s= L%d[{%s}];' % (p['F'], n, index))
        elif kind == 'ALU':
            mode = int(par.get('ALU_MODE', '0'))
            a = (p['I0'], p['I1'], p.get('I3', "1'b0 "))
            out.append('wire S%d = %s;' % (n, ALU_S[mode].format(*a)))
            out.append('assign %s= S%d ^ (%s);' % (p['SUM'], n, p['CIN']))
            if 'COUT' in p:
                out.append('assign %s= S%d ? (%s) : (%s);'
                           % (p['COUT'], n, p['CIN'], ALU_C[mode].format(*a)))
        elif kind.startswith('MUX2'):
            out.append('assign %s= (%s) ? (%s) : (%s);'
                       % (p['O'], p['S0'], p['I1'], p['I0']))
        elif kind in ('IBUF', 'OBUF'):
            out.append('assign %s= %s;' % (p['O'], p['I']))
        elif kind == 'INV':
            out.append('assign %s= ~(%s);' % (p['O'], p['I']))
        elif kind == 'GND':
            out.append("assign %s= 1'b0;" % p['G'])
        elif kind == 'VCC':
            out.append("assign %s= 1'b1;" % p['V'])
        elif kind == 'GSR':
            pass
        elif kind.startswith('RAM16'):
            for b in range(4):
                out.append('reg [15:0] M%d_%d = %s;'
                           % (n, b, par.get('INIT_%d' % b, "16'h0000")))
            read = p['AD'] if kind == 'RAM16S4' else p['RAD']
            write = p['AD'] if kind == 'RAM16S4' else p['WAD']
            out.append('wire [3:0] A%d = %s;' % (n, read))
            out.append('wire [3:0] W%d = %s;' % (n, write))
            out.append('wire [3:0] I%d = %s;' % (n, p['DI']))
            out.append('assign %s= {M%d_3[A%d], M%d_2[A%d], M%d_1[A%d], M%d_0[A%d]};'
                       % (p['DO'], n, n, n, n, n, n, n, n))
            stmt = 'if (%s) begin %s end' % (
                p['WRE'], ' '.join('M%d_%d[W%d] <= I%d[%d];' % (n, b, n, n, b)
                                   for b in range(4)))
            clocked[p['CLK']].append(stmt)
        elif kind == 'pROM':
            width = int(par['BIT_WIDTH'])
            if par.get('READ_MODE', "1'b0") != "1'b0" or par.get('RESET_MODE') != '"SYNC"' or width not in (8, 16, 32):
                sys.exit('pROM mode not handled')
            whole = 0
            for k in range(64):
                v = par.get('INIT_RAM_%02X' % k)
                if v:
                    whole |= int(v.split("'h")[1].replace('_', ''), 16) << (256 * k)
            depth = 16384 // width
            low = {8: 3, 16: 4, 32: 5}[width]
            out.append('reg [31:0] PR%d [0:%d];' % (n, depth - 1))
            out.append('initial begin')
            out += ["  PR%d[%d] = 32'h%x;" % (n, w, (whole >> (w * width)) & ((1 << width) - 1))
                    for w in range(depth)]
            out.append('end')
            out.append('reg [31:0] Q%d = 32\'d0;' % n)
            out.append('wire [13:0] PA%d = %s;' % (n, p['AD']))
            out.append('assign %s= Q%d;' % (p['DO'], n))
            clocked[p['CLK']].append(
                "if (%s) Q%d <= 32'd0; else if (%s) Q%d <= PR%d[PA%d[13:%d]];"
                % (p['RESET'], n, p['CE'], n, n, n, low))
        elif kind.startswith('DFF'):
            ones = kind in ('DFFS', 'DFFSE', 'DFFP', 'DFFPE')
            init = par.get('INIT', "1'b1" if ones else "1'b0")
            out.append('reg Q%d = %s;' % (n, init))
            out.append('assign %s= Q%d;' % (p['Q'], n))
            load = 'Q%d <= %s;' % (n, p['D'])
            ce = p.get('CE')
            if kind in ('DFF', 'DFFE'):
                grouped[(p['CLK'], None, ce)].append((None, load))
            elif kind in ('DFFR', 'DFFRE', 'DFFS', 'DFFSE'):
                pin, value = ('SET', 1) if ones else ('RESET', 0)
                grouped[(p['CLK'], p[pin], ce)].append(
                    ("Q%d <= 1'b%d;" % (n, value), load))
            elif kind in ('DFFC', 'DFFCE', 'DFFP', 'DFFPE'):
                pin, value = ('PRESET', 1) if ones else ('CLEAR', 0)
                asynchronous[(p['CLK'], p[pin], ce)].append(
                    ("Q%d <= 1'b%d;" % (n, value), load))
            else:
                sys.exit('flip-flop not handled: ' + kind)
        else:
            sys.exit('primitive not handled: ' + kind)

    def body(items, reset, ce):
        loads = ' '.join(load for _, load in items)
        if ce is not None:
            loads = 'if (%s) begin %s end' % (ce, loads)
        if reset is not None:
            loads = 'if (%s) begin %s end else begin %s end' % (
                reset, ' '.join(r for r, _ in items), loads)
        return loads

    for (clk, reset, ce), items in grouped.items():
        clocked[clk].append(body(items, reset, ce))
    for clk, stmts in clocked.items():
        out.append('always @(posedge %s) begin' % clk)
        out += ['  ' + s for s in stmts]
        out.append('end')
    controls = {}
    for (clk, asyn, ce), items in asynchronous.items():
        if asyn not in controls:
            controls[asyn] = 'R%d' % (len(controls) + 1)
            out.append('wire %s = %s;' % (controls[asyn], asyn))
        r = controls[asyn]
        out.append('always @(posedge %s or posedge %s)' % (clk, r))
        out.append('  ' + body(items, r, ce))
    print('%d groups of flip-flops' % (len(grouped) + len(asynchronous)))
    out.append('endmodule')
    open(dst, 'w').write('// generated by tools/netlist_fast.py from Gowin\'s '
                         'netlist; do not edit\n`timescale 1ns/1ps\n'
                         + '\n'.join(out) + '\n')
    library = open(PRIM_SIM, encoding='latin-1').read()
    models = ['// Gowin primitive models, copied from prim_sim.v for local '
              'simulation\n`timescale 1ns/1ps\n']
    own = set(os.environ.get('NETLIST_OWN_MODELS', '').split())
    for kind in sorted(kept - own):
        found = re.search(r'^module\s+%s\b.*?^endmodule' % kind, library,
                          re.M | re.S)
        if not found:
            sys.exit('no model for ' + kind)
        # the global reset is never pulled here
        models.append(found.group(0).replace('GSR.GSRO', "1'b1") + '\n')
    open(prims, 'w').write('\n'.join(models))
    print('%s: %s' % (dst, ', '.join('%d %s' % (v, k) for k, v in sorted(counts.items()))))


if __name__ == '__main__':
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    main(*sys.argv[1:])
