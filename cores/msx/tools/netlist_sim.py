#!/usr/bin/env python3
"""netlist_sim.py impl/pnr/msx.vo sim/core/gen/msx_sim.v

Rewrites Gowin's simulation netlist of the WHOLE core (one module instance per LUT,
flip-flop and memory) as plain assigns and always blocks that Verilator runs fast.
Written for this project after ../zx81/tools/netlist_fast.py; the behaviour of the
primitives follows Gowin's simlib/gw2a/prim_sim.v.

What differs from the netlist, all of it at the edges of the chip:
  * the PLLs and clock dividers are removed: clk_108m, clk_54m, clk_27m and the PLL
    lock are inputs of the new module, driven by the bench in the built phase relation;
  * two-way pins become <name>_i / <name>_o / <name>_oe ports (oe = 1: driven);
  * the TMDS serialisers and LVDS buffers are removed: tmds0/1/2 are the 10-bit words
    given to the serialisers (what leaves on HDMI);
  * the SDRAM clock pin is what the ODDR cell makes of clk_108m (its inverse).
Anything the script does not know stops it.
"""
import collections
import re
import sys

INST = re.compile(r'^([A-Za-z]\w*)\s+(\\\S+\s|\w+)\s*\($')
ALU_S = {0: '({0}) ^ ({1})', 1: '({0}) ^ ~({1})',
         2: '({2}) ? ({0}) ^ ({1}) : ({0}) ^ ~({1})', 3: '({0}) ^ ~({1})',
         4: '({0}) ^ ~({1})', 5: '~({0}) ^ ({1})', 6: '({0})', 7: '~({0})',
         8: '({2}) ? ({0}) : ~({0})', 9: '({0}) & ({1})'}
ALU_C = {0: '({0})', 1: '({0})', 2: '({0})', 3: "1'b1", 4: '({0})',
         5: '({1})', 6: "1'b0", 7: "1'b1", 8: '({0})', 9: '({0}) & ({1})'}


def num(v):
    v = v.strip().strip('"')
    m = re.match(r"(\d+)'([bh])([0-9a-fA-F_]+)", v)
    if m:
        return int(m.group(3).replace('_', ''), 2 if m.group(2) == 'b' else 16)
    return v


def whole_init(par, row_bits):
    v = 0
    for k in range(64):
        s = par.get('INIT_RAM_%02X' % k)
        if s:
            v |= num(s) << (row_bits * k)
    return v


def main(src, dst):
    lines = open(src, encoding='latin-1').read().splitlines()
    decls, assigns, instances, params = [], [], [], collections.defaultdict(dict)
    ports = []
    i, state = 0, 'head'
    while i < len(lines):
        line = re.sub(r'^\s*\(\*.*?\*\)\s*', '', lines[i].rstrip())      # Gowin's attributes
        s = line.strip()
        m = INST.match(line)
        if m and m.group(1) not in ('module',):
            kind, name = m.group(1), m.group(2).strip()
            body = []
            i += 1
            while True:
                body.append(lines[i].strip())
                if lines[i].rstrip().endswith(');'):
                    break
                i += 1
            text = ' '.join(body)[:-2].strip()
            p = {pm.group(1): pm.group(2).strip() + ' ' for pm in
                 re.finditer(r'\.(\w+)\(((?:[^()]|\([^()]*\))*)\)', text)}
            instances.append((kind, name, p))
        elif s.startswith('defparam'):
            d = re.match(r'defparam\s+(\\\S+|\w+)\s*\.(\w+)\s*=\s*(.*?);', s)
            if not d:
                sys.exit('defparam not understood: ' + s)
            params[d.group(1).strip()][d.group(2)] = d.group(3).strip()
        elif s.startswith('wire '):
            decls.append(s)
        elif re.match(r'(input|output|inout)\b', s):
            ports.append(s)
        elif s.startswith('assign '):
            assigns.append(s)
        elif s.startswith('module'):
            state = 'ports'
            while not lines[i].rstrip().endswith(');'):
                i += 1
        elif s.startswith('endmodule'):
            break
        elif s and not s.startswith('//') and not s.startswith('`'):
            sys.exit('line not understood: ' + s)
        i += 1

    # ---- clocks: the generators go away, their outputs become inputs
    gen = {}        # netlist net -> bench input
    for kind, name, p in instances:
        if kind == 'rPLL' and 'clk_main' in name:
            gen[p['CLKOUT'].strip()] = 'sim_clk108'
            gen[p['LOCK'].strip()] = 'sim_lock'
        elif kind == 'rPLL':
            gen[p['LOCK'].strip()] = 'sim_lock'
            gen[p['CLKOUT'].strip()] = "sim_clk135"
        elif kind == 'CLKDIV':
            div = num(params[name]['DIV_MODE'])
            gen[p['CLKOUT'].strip()] = {'4': 'sim_clk27', '2': 'sim_clk54'}[str(div)]
    if sorted(set(gen.values())) != ['sim_clk108', 'sim_clk135', 'sim_clk27', 'sim_clk54', 'sim_lock']:
        sys.exit('clock generators not as expected: %r' % gen)
    clock_alias = {net: ('posedge', net) for net in gen}
    # a clock made by inverting another: clock on the other edge of the source
    inverted = {}
    for kind, name, p in instances:
        if kind == 'INV':
            inverted[p['O'].strip()] = p['I'].strip()

    def edge(clk):
        c = clk.strip()
        if c in inverted:
            return 'negedge %s ' % inverted[c]
        return 'posedge %s ' % c

    top_in, top_out, io = [], [], []
    for s in ports:
        m = re.match(r'(input|output|inout)\s*(\[\d+:\d+\])?\s*(\w+);', s)
        d, rng, nm = m.group(1), m.group(2) or '', m.group(3)
        {'input': top_in, 'output': top_out, 'inout': io}[d].append((rng, nm))
    drop_out = {'data_p', 'data_n', 'clk_p', 'clk_n'}
    top_out = [(r, n) for r, n in top_out if n not in drop_out]

    new_ports = []
    body_decls = []
    out = []
    for r, n in top_in:
        new_ports.append('input %s %s' % (r, n))
    for n in ('sim_clk108', 'sim_clk54', 'sim_clk27', 'sim_clk135', 'sim_lock'):
        new_ports.append('input %s' % n)
    for r, n in top_out:
        new_ports.append('output %s %s' % (r, n))
    for r, n in io:
        for suffix, d in (('_i', 'input'), ('_o', 'output'), ('_oe', 'output')):
            new_ports.append('%s %s %s%s' % (d, r, n, suffix))
    for k in range(3):
        new_ports.append('output [9:0] tmds%d' % k)
    for probe, w in (('dbg_addr', 16), ('dbg_cpu_din', 8), ('dbg_audio', 16), ('dbg_slot', 8),
                     ('dbg_busy', 1), ('dbg_cart', 1), ('dbg_kind', 3)):
        new_ports.append('output [%d:0] %s' % (w - 1, probe))

    port_names = {n for _, n in top_in + top_out + io}
    for s in decls:
        m = re.match(r'wire\s*(\[\d+:\d+\])?\s*(\\\S+|\w+)\s*;', s)
        if not m:
            sys.exit('wire not understood: ' + s)
        if m.group(2) in port_names:
            continue
        body_decls.append(s)
    names = {re.match(r'wire\s*(\[\d+:\d+\])?\s*(\\\S+|\w+)', s).group(2) for s in body_decls}
    out += body_decls
    for net, src_ in gen.items():
        out.append('assign %s = %s;' % (net + ' ', src_))
    out += assigns

    clocked = collections.defaultdict(list)
    grouped = collections.defaultdict(list)
    asynchronous = collections.defaultdict(list)
    counts = collections.Counter()
    tmds = {}
    bit_of = re.compile(r'^(\w+)(?:\[(\d+)\])?$')
    n = 0
    for kind, inst, p in instances:
        n += 1
        counts[kind] += 1
        par = params.get(inst, {})
        if re.match(r'LUT[1-4]$', kind):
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
            out.append('assign %s= (%s) ? (%s) : (%s);' % (p['O'], p['S0'], p['I1'], p['I0']))
        elif kind in ('IBUF', 'OBUF'):
            o, i_ = p['O'].strip(), p['I'].strip()
            m = bit_of.match(i_)
            if kind == 'IBUF' and m and m.group(1) in {nm for _, nm in io}:
                i_ = '%s_i%s' % (m.group(1), '[%s]' % m.group(2) if m.group(2) else '')
            m = bit_of.match(o)
            if kind == 'OBUF' and m and m.group(1) in {nm for _, nm in io}:
                sel = '[%s]' % m.group(2) if m.group(2) else ''
                out.append('assign %s_o%s = %s ;' % (m.group(1), sel, i_))
                out.append("assign %s_oe%s = 1'b1;" % (m.group(1), sel))
            else:
                out.append('assign %s = %s ;' % (o, i_))
        elif kind == 'IOBUF':
            m = bit_of.match(p['IO'].strip())
            base, sel = m.group(1), '[%s]' % m.group(2) if m.group(2) else ''
            out.append('assign %s= %s_i%s;' % (p['O'], base, sel))
            out.append('assign %s_o%s = %s;' % (base, sel, p['I']))
            out.append('assign %s_oe%s = ~(%s);' % (base, sel, p['OEN']))
        elif kind == 'INV':
            out.append('assign %s= ~(%s);' % (p['O'], p['I']))
        elif kind == 'GND':
            out.append("assign %s= 1'b0;" % p['G'])
        elif kind == 'VCC':
            out.append("assign %s= 1'b1;" % p['V'])
        elif kind in ('GSR', 'ELVDS_OBUF', 'rPLL', 'CLKDIV'):
            pass
        elif kind == 'ODDR':
            out.append('assign %s= (%s) ? (%s) : (%s);' % (p['Q0'], p['CLK'], p['D0'], p['D1']))
        elif kind == 'OSER10':
            k = int(re.search(r'gwSer(\d)', inst).group(1))
            tmds[k] = ', '.join(p['D%d' % b] for b in range(9, -1, -1))
        elif kind.startswith('RAM16'):
            nbits = {'RAM16S1': 1, 'RAM16SDP1': 1, 'RAM16S4': 4, 'RAM16SDP4': 4}[kind]
            for b in range(nbits):
                key = 'INIT_%d' % b if nbits > 1 else 'INIT_0'
                out.append('reg [15:0] M%d_%d = %s;' % (n, b, par.get(key, "16'h0000")))
            single = kind in ('RAM16S1', 'RAM16S4')
            out.append('wire [3:0] A%d = %s;' % (n, p['AD'] if single else p['RAD']))
            out.append('wire [3:0] W%d = %s;' % (n, p['AD'] if single else p['WAD']))
            out.append('wire [%d:0] I%d = %s;' % (nbits - 1, n, p['DI']))
            out.append('assign %s= {%s};' % (p['DO'], ', '.join(
                'M%d_%d[A%d]' % (n, b, n) for b in range(nbits - 1, -1, -1))))
            clocked[edge(p['CLK'])].append('if (%s) begin %s end' % (p['WRE'], ' '.join(
                'M%d_%d[W%d] <= I%d[%d];' % (n, b, n, n, b) for b in range(nbits))))
        elif kind in ('pROM', 'SP', 'SDPB', 'SDPX9B', 'DPB'):
            if kind in ('pROM', 'SP'):
                width = int(par['BIT_WIDTH'])
                if num(par.get('READ_MODE', "1'b0")) != 0:
                    sys.exit(inst + ': pipelined read not handled')
            else:
                width = int(par['BIT_WIDTH_0'])
                if int(par['BIT_WIDTH_1']) != width:
                    sys.exit(inst + ': two widths not handled')
                for key in ('READ_MODE', 'READ_MODE0', 'READ_MODE1'):
                    if num(par.get(key, "1'b0")) != 0:
                        sys.exit(inst + ': pipelined read not handled')
            if width not in (1, 8, 9, 16):
                sys.exit(inst + ': width %d not handled' % width)
            x9 = kind == 'SDPX9B'
            total = 18432 if x9 else 16384
            depth = total // width
            low = {1: 0, 8: 3, 9: 3, 16: 4}[width]
            whole = whole_init(par, 288 if x9 else 256)
            out.append('reg [%d:0] B%d [0:%d];' % (width - 1, n, depth - 1))
            out.append('initial begin')
            for w in range(depth):
                v = (whole >> (w * width)) & ((1 << width) - 1)
                out.append("  B%d[%d] = %d'h%x;" % (n, w, width, v))
            out.append('end')
            adr = lambda net: '%s[13:%d]' % (net, low)
            if kind == 'pROM':
                out.append("reg [%d:0] Q%d = 0;" % (width - 1, n))
                out.append('wire [13:0] PA%d = %s;' % (n, p['AD']))
                out.append('assign %s= Q%d;' % (p['DO'], n))
                clocked[edge(p['CLK'])].append(
                    "if (%s) Q%d <= 0; else if (%s) Q%d <= B%d[%s];"
                    % (p['RESET'], n, p['CE'], n, n, adr('PA%d' % n)))
            elif kind == 'SP':
                mode = num(par.get('WRITE_MODE', "2'b00"))
                out.append("reg [%d:0] Q%d = 0;" % (width - 1, n))
                out.append('wire [13:0] PA%d = %s;' % (n, p['AD']))
                out.append('wire [31:0] DI%d = %s;' % (n, p['DI']))
                out.append('assign %s= Q%d;' % (p['DO'], n))
                if width == 16:
                    write = ('if (PA%d[0]) B%d[%s][7:0] <= DI%d[7:0]; if (PA%d[1]) B%d[%s][15:8] <= DI%d[15:8];'
                             % (n, n, adr('PA%d' % n), n, n, n, adr('PA%d' % n), n))
                else:
                    write = 'B%d[%s] <= DI%d[%d:0];' % (n, adr('PA%d' % n), n, width - 1)
                read = 'Q%d <= B%d[%s];' % (n, n, adr('PA%d' % n))
                if mode == 0:
                    after = 'if (!(%s)) %s' % (p['WRE'], read)
                elif mode == 1:
                    after = 'if (%s) Q%d <= DI%d[%d:0]; else %s' % (p['WRE'], n, n, width - 1, read)
                else:
                    after = read
                clocked[edge(p['CLK'])].append(
                    'if ((%s) && (%s)) begin %s end if (%s) Q%d <= 0; else if (%s) begin %s end'
                    % (p['CE'], p['WRE'], write, p['RESET'], n, p['CE'], after))
            elif kind in ('SDPB', 'SDPX9B'):
                out.append("reg [%d:0] Q%d = 0;" % (width - 1, n))
                out.append('wire [13:0] WA%d = %s;' % (n, p['ADA']))
                out.append('wire [13:0] RA%d = %s;' % (n, p['ADB']))
                out.append('wire [35:0] DI%d = %s;' % (n, p['DI']))
                out.append('assign %s= Q%d;' % (p['DO'], n))
                clocked[edge(p['CLKA'])].append(
                    'if (%s) B%d[%s] <= DI%d[%d:0];' % (p['CEA'], n, adr('WA%d' % n), n, width - 1))
                clocked[edge(p['CLKB'])].append(
                    'if (%s) Q%d <= 0; else if (%s) Q%d <= B%d[%s];'
                    % (p['RESETB'], n, p['CEB'], n, n, adr('RA%d' % n)))
            else:   # DPB
                for side, wm in (('A', 'WRITE_MODE0'), ('B', 'WRITE_MODE1')):
                    mode = num(par.get(wm, "2'b00"))
                    out.append("reg [%d:0] Q%s%d = 0;" % (width - 1, side, n))
                    out.append('wire [13:0] A%s%d = %s;' % (side, n, p['AD' + side]))
                    out.append('wire [15:0] DI%s%d = %s;' % (side, n, p['DI' + side]))
                    out.append('assign %s= Q%s%d;' % (p['DO' + side], side, n))
                    a = adr('A%s%d' % (side, n))
                    wre, ce, rst = p['WRE' + side], p['CE' + side], p['RESET' + side]
                    read = 'Q%s%d <= B%d[%s];' % (side, n, n, a)
                    if mode == 0:
                        after = 'if (!(%s)) %s' % (wre, read)
                    elif mode == 1:
                        after = 'if (%s) Q%s%d <= DI%s%d[%d:0]; else %s' % (wre, side, n, side, n, width - 1, read)
                    else:
                        after = read
                    clocked[edge(p['CLK' + side])].append(
                        'if ((%s) && (%s)) B%d[%s] <= DI%s%d[%d:0]; if (%s) Q%s%d <= 0; else if (%s) begin %s end'
                        % (ce, wre, n, a, side, n, width - 1, rst, side, n, ce, after))
        elif kind == 'MULT18X18':
            for key in ('AREG', 'BREG', 'OUT_REG', 'PIPE_REG'):
                if num(par.get(key, "1'b0")) != 0:
                    sys.exit(inst + ': registered multiplier not handled')
            for s_, sign in (('A', 'ASIGN'), ('B', 'BSIGN')):
                out.append('wire [17:0] M%s%d = %s;' % (s_, n, p[s_]))
                out.append('wire [35:0] X%s%d = {{18{(%s) & M%s%d[17]}}, M%s%d};' % (s_, n, p[sign], s_, n, s_, n))
            out.append('assign %s= XA%d * XB%d;' % (p['DOUT'], n, n))
        elif kind == 'MULTADDALU18X18':
            if (num(par.get('MULTADDALU18X18_MODE', '0')) not in (0, '0') or num(par.get('CREG', "1'b0")) != 1
                    or any(num(par.get(k, "1'b0")) != 0 for k in ('A0REG', 'A1REG', 'B0REG', 'B1REG', 'OUT_REG',
                           'PIPE0_REG', 'PIPE1_REG', 'B_ADD_SUB', 'C_ADD_SUB'))):
                sys.exit(inst + ': multiply-add mode not handled')
            for s_, sign, bit in (('A0', 'ASIGN', 0), ('B0', 'BSIGN', 0), ('A1', 'ASIGN', 1), ('B1', 'BSIGN', 1)):
                out.append('wire [17:0] M%s_%d = %s;' % (s_, n, p[s_]))
                out.append('wire [1:0] G%s_%d = %s;' % (s_, n, p[sign]))
                out.append('wire [54:0] X%s_%d = {{37{G%s_%d[%d] & M%s_%d[17]}}, M%s_%d};'
                           % (s_, n, s_, n, bit, s_, n, s_, n))
            out.append('reg [53:0] CR%d = 0;' % n)
            out.append('wire [53:0] CIN%d = %s;' % (n, p['C']))
            out.append('wire [54:0] DX%d = XA0_%d * XB0_%d + XA1_%d * XB1_%d + {1\'b0, CR%d};' % (n, n, n, n, n, n))
            out.append('assign %s= DX%d[53:0];' % (p['DOUT'], n))
            asynchronous[(edge(p['CLK']), p['RESET'], p['CE'])].append(
                ('CR%d <= 0;' % n, 'CR%d <= CIN%d;' % (n, n)))
        elif kind.startswith('DFF'):
            ones = kind in ('DFFS', 'DFFSE', 'DFFP', 'DFFPE')
            init = par.get('INIT', "1'b1" if ones else "1'b0")
            out.append('reg Q%d = %s;' % (n, init))
            out.append('assign %s= Q%d;' % (p['Q'], n))
            load = 'Q%d <= %s;' % (n, p['D'])
            ce = p.get('CE')
            if kind in ('DFF', 'DFFE'):
                grouped[(edge(p['CLK']), None, ce)].append((None, load))
            elif kind in ('DFFR', 'DFFRE', 'DFFS', 'DFFSE'):
                pin, value = ('SET', 1) if ones else ('RESET', 0)
                grouped[(edge(p['CLK']), p[pin], ce)].append(("Q%d <= 1'b%d;" % (n, value), load))
            elif kind in ('DFFC', 'DFFCE', 'DFFP', 'DFFPE'):
                pin, value = ('PRESET', 1) if ones else ('CLEAR', 0)
                asynchronous[(edge(p['CLK']), p[pin], ce)].append(("Q%d <= 1'b%d;" % (n, value), load))
            else:
                sys.exit('flip-flop not handled: ' + kind)
        else:
            sys.exit('primitive not handled: %s (%s)' % (kind, inst))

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
        out.append('always @(%s) begin' % clk)
        out += ['  ' + s for s in stmts]
        out.append('end')
    controls = {}
    for (clk, asyn, ce), items in asynchronous.items():
        if asyn not in controls:
            controls[asyn] = 'AR%d' % (len(controls) + 1)
            out.append('wire %s = %s;' % (controls[asyn], asyn))
        r = controls[asyn]
        out.append('always @(%s or posedge %s)' % (clk, r))
        out.append('  ' + body(items, r, ce))

    for k in range(3):
        out.append('assign tmds%d = {%s};' % (k, tmds[k]))
    # probes: nets Gowin keeps by name
    def probe(port, net, width):
        if net in names:
            out.append('assign %s = %s;' % (port, net))
        else:
            print('probe %s: no net %s' % (port, net))
            out.append("assign %s = %d'd0;" % (port, width))
    probe('dbg_addr', 'A_i', 16)
    probe('dbg_cpu_din', 'cpu_din', 8)
    probe('dbg_audio', 'audio_sample', 16)
    probe('dbg_slot', 'ppi_port_a', 8)
    # the cartridge loader (zero in a netlist without it)
    probe('dbg_busy', 'ld_busy', 1)
    probe('dbg_cart', 'cart_present', 1)
    probe('dbg_kind', 'cart_kind', 3)
    text = ('// generated by tools/netlist_sim.py from Gowin\'s netlist; do not edit\n'
            'module msx_sim (\n  ' + ',\n  '.join(new_ports) + '\n);\n' + '\n'.join(out) + '\nendmodule\n')
    open(dst, 'w').write(text)
    print('%s: %s' % (dst, ', '.join('%d %s' % (v, k) for k, v in sorted(counts.items()))))
    print('clock edges used: ' + ', '.join(sorted({c.strip() for c in clocked} | {c[0].strip() for c in asynchronous})))


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(*sys.argv[1:])
