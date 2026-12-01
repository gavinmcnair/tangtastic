#!/usr/bin/env python3
"""The program and tables of the better sound (rtl/bbc_sound.v and
tools/sound_fixed.cpp both run exactly these files):

  rtl/sound_prog.hex  512 x 36  the program, once per output sample
  rtl/sound_data.hex  512 x 36  its variables and 36 bit constants
  rtl/sound_coef.mem  512 x 18  coefficients; 256-511: 32 for each setting
  rtl/sound_tab.mem  8192 x 18  eleven half waves of 512, then the phase steps

An instruction takes three clocks.  Word:
  [35:32] op   [31:29] source, or what ST writes   [28:26] address mode
  [25:17] address   [16:8] coefficient address (MOV: destination)
  [7:6] channel   [5:3] coefficient variant   [0] only on odd samples
"""
import math
import os
import sys

RTL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "rtl")
FS = 48000.0

OPS = {n: i for i, n in enumerate(
    "END MAC MLD MACX MLDX LDA ADD SUB ST MOV LDX LDPH SETD OUT".split())}
DATA, TAB, CHOR, ECHO, IN = range(5)
# address modes: data 0 plain, 1 the channel's bright bus beside the soft one;
# table 0 the channel's wave, 1 a fixed table, 2 channel's step, 3 bass step
V_NONE, V_MODE, V_PHASE, V_COUNT, V_SIGN, V_BASS = range(6)
INPUTS = dict(AMPT=0, FRAC=1, DF=2, BPEAK=3, BFRAC=4, NOISE=5, FLAT=6, VOL=7, ZERO=8)
T_SINE, T_BASS = 5, 10
ONE = 65536

# ------------------------------------------------------------------ variables
data_names, data_init = {}, []


def var(name, init=0, align=1):
    while len(data_init) % align:
        data_init.append(0)
    data_names[name] = len(data_init)
    data_init.append(init)
    return data_names[name]


# ------------------------------------------------------------------ coefficients
coef = [0] * 512
coef_next = [0]
coef_names = {}


def k(value):
    """a constant coefficient, shared"""
    assert -131072 <= value <= 131071, value
    key = ("c", value)
    if key not in coef_names:
        coef_names[key] = coef_next[0]
        coef[coef_next[0]] = value
        coef_next[0] += 1
    return coef_names[key]


def kvec(name, values):
    """a group picked by a variant: aligned to its size"""
    n = len(values)
    while coef_next[0] % (n if n != 2 else 2):
        coef_next[0] += 1
    a = coef_next[0]
    for i, v in enumerate(values):
        assert -131072 <= v <= 131071, (name, v)
        coef[a + i] = v
    coef_next[0] += n
    return a


def biquad(f, hp, q=0.7071):
    w = 2 * math.pi * f / FS
    c, al = math.cos(w), math.sin(w) / (2 * q)
    a0 = 1 + al
    b0 = ((1 + c) / 2 if hp else (1 - c) / 2) / a0
    b = [round(b0 * ONE)]
    b += [-2 * b[0] if hp else 2 * b[0], b[0]]
    return b + [round(2 * c / a0 * ONE), round(-(1 - al) / a0 * ONE)]


THRU = [ONE, 0, 0, 0, 0]

# per setting: 0 Original (unused), 1 Clean, 2 Wide, 3 Hollow, 4 Echo, 5 Bass
MODE_NAMES = ("panL0 panL1 panL2 panR0 panR1 panR2 nzin nzdry flin fldry "
              "dry wet bright bass echo gain").split() + \
             ["s%dc%d" % (s, i) for s in range(3) for i in range(5)]
# gain: pcm out per pcm in at the default volume, times 16384.  Set so that
# each setting is 8 dB louder than Original on the Citadel 2 tune.
GAIN = {1: 2.52, 2: 3.10, 3: 3.17, 4: 2.88, 5: 2.61}


def mode_block(m):
    clean, spread = m == 1, m >= 4
    pan = [1.35, 1.0, 0.65] if spread else [1.0, 1.0, 1.0]
    d = dict(zip(MODE_NAMES[:6], [round(p * ONE) for p in pan + [2 - p for p in pan]]))
    d.update(nzin=ONE if clean or spread else 0, nzdry=0 if clean or spread else ONE,
             flin=ONE if clean else 0, fldry=0 if clean else ONE,
             dry=ONE if clean else round(0.7 * ONE), wet=0 if clean else round(0.45 * ONE),
             bright=0 if clean else ONE // 2, bass=ONE if m == 5 else 0,
             echo=ONE if m >= 4 else 0, gain=round(GAIN[m] * 16384))
    stages = [biquad(30, True), biquad(6000, False), THRU] if clean else \
        [biquad(110, True), biquad(2400, False, 0.54), biquad(2400, False, 1.3)]
    for s in range(3):
        for i in range(5):
            d["s%dc%d" % (s, i)] = stages[s][i]
    return [d[n] for n in MODE_NAMES]


for m in range(8):
    if 1 <= m <= 5:
        for i, v in enumerate(mode_block(m)):
            coef[256 + m * 32 + i] = v


def km(name):
    return (MODE_NAMES.index(name), V_MODE)


# ------------------------------------------------------------------ instructions
prog = []


def ins(op, src=DATA, amode=0, addr=0, kf=0, ch=0, variant=0, odd=0):
    prog.append(OPS[op] << 32 | src << 29 | amode << 26 | addr << 17 | kf << 8 |
                ch << 6 | variant << 3 | odd)


def operand(s, ch=0):
    """('d', name[, bright]) ('in', name) ('wave', off) ('tab', t, off)
    ('step') ('bstep') ('chor', side, off) ('echo', line)"""
    if isinstance(s, str):
        return dict(src=DATA, addr=data_names[s], ch=ch)
    t = s[0]
    if t == "d":
        return dict(src=DATA, amode=1, addr=data_names[s[1]], ch=ch)
    if t == "in":
        return dict(src=IN, addr=INPUTS[s[1]], ch=ch)
    if t == "wave":
        return dict(src=TAB, amode=0, addr=s[1], ch=ch)
    if t == "tab":
        return dict(src=TAB, amode=1, addr=s[1] | s[2] << 4)
    if t == "step":
        return dict(src=TAB, amode=2, ch=ch)
    if t == "bstep":
        return dict(src=TAB, amode=3)
    if t == "chor":
        return dict(src=CHOR, addr=s[1] << 1 | s[2])
    if t == "echo":
        return dict(src=ECHO, addr=s[1])
    raise ValueError(s)


def load(op, s, ch=0):
    ins(op, **operand(s, ch))


def mul(op, coefficient, s, ch=0):
    """MAC / MLD: coefficient is a value, (index, variant) or ('v', addr, variant)"""
    if isinstance(coefficient, int):
        kf, variant = k(coefficient), V_NONE
    elif coefficient[0] == "v":
        kf, variant = coefficient[1], coefficient[2]
    else:
        kf, variant = coefficient
    o = operand(s, ch)
    o["ch"] = ch
    ins(op, kf=kf, variant=variant, **o)


def st(dst, shift=1, odd=0, bright=False, ch=0):
    """shift 0 all 36 bits, 1 ACC>>16 saturated to 18, 2 ACC's low 16, 3 ACC
    saturated to 18"""
    ins("ST", src=DATA, amode=1 if bright else 0, addr=data_names[dst], kf=shift, ch=ch,
        odd=odd)


def mov(a, b, odd=0):
    ins("MOV", addr=data_names[a], kf=data_names[b], odd=odd)


# ------------------------------------------------------------------ variables
var("ZERO")
for c in range(3):
    var("AQ%d" % c), var("PH%d" % c)
var("T0"), var("T1"), var("S0"), var("D"), var("V"), var("AMP")
var("BL", align=2), var("BLb"), var("BR", align=2), var("BRb")
var("NZ"), var("FL"), var("DX")
var("BAQ"), var("BPH"), var("WANT"), var("BASS")
var("LFO"), var("LFOSTEP", round(0.55 / FS * 2 ** 32)), var("SIN")
var("CHBASE", round(0.014 * FS * 256) << 16)
var("BB"), var("CUR"), var("CA"), var("CD"), var("W")
var("ESQ"), var("EA"), var("EB"), var("ELc"), var("ERc"), var("ELp"), var("ERp"), var("E")
var("PRE"), var("G"), var("OUT0"), var("OUT1")


def chain(name, stages):
    """histories of a row of biquads: n0 is stage n's input, (n+1)0 its output"""
    for n in range(stages + 1):
        for i in range(3):
            var("%s%d_%d" % (name, n, i))
    for n in range(stages):
        var("%sr%d" % (name, n))


chain("L", 3), chain("R", 3), chain("Q", 2)


def filters(name, coefficients):
    """coefficients(stage) -> five (kf, variant)"""
    n = len(coefficients)
    for s in range(n):
        c = coefficients[s]
        load("LDA", "%sr%d" % (name, s))
        for i, (stage, age) in enumerate(((s, 0), (s, 1), (s, 2), (s + 1, 1), (s + 1, 2))):
            mul("MAC", c[i], "%s%d_%d" % (name, stage, age))
        st("%s%d_0" % (name, s + 1), 1)
        st("%sr%d" % (name, s), 2)
    for s in range(n + 1):
        mov("%s%d_1" % (name, s), "%s%d_2" % (name, s))
        mov("%s%d_0" % (name, s), "%s%d_1" % (name, s))


# ------------------------------------------------------------------ the program
load("LDA", "ZERO")
for b in ("BL", "BLb", "BR", "BRb"):
    st(b, 0)

# three voices
UP = kvec("amp", [2048])
for c in range(3):
    # volume, eased over 32 samples; AMP = level x 64
    load("LDA", "AQ%d" % c)
    st("T0", 1)
    load("LDA", ("in", "AMPT"), c)
    load("SUB", "T0")
    st("T1", 0)
    load("LDA", "AQ%d" % c)
    mul("MAC", 2048, "T1")
    st("AQ%d" % c, 0)
    st("AMP", 1)
    # phase
    load("LDA", "PH%d" % c)
    mul("MAC", 16384, ("step",), c)
    st("PH%d" % c, 0)
    ins("LDPH")
    # two points of the wave and the line between them
    load("LDA", ("wave", 0), c)
    st("S0", 0)
    load("LDA", ("wave", 1), c)
    load("SUB", "S0")
    st("D", 0)
    load("LDX", ("in", "FRAC"))
    mul("MLD", ONE, "S0")
    load("MACX", "D")
    st("V", 1)
    load("LDX", "AMP")
    load("MLDX", "V")
    st("V", 1)
    # placed left and right, into the soft or the bright bus
    for side, bus in (("L", "BL"), ("R", "BR")):
        load("LDA", ("d", bus), c)
        mul("MAC", (MODE_NAMES.index("pan%s%d" % (side, c)), V_MODE), "V")
        st(bus, 0, bright=True, ch=c)

# noise and sampled sound: the mean of the chip's ticks since the last sample
COUNT = kvec("count", [round(8 / 5 * ONE), round(8 / 6 * ONE)])
mul("MLD", ("v", COUNT, V_COUNT), ("in", "NOISE"))
st("NZ", 1)
mul("MLD", ("v", COUNT, V_COUNT), ("in", "FLAT"))
st("FL", 1)
# what goes round the effects: 30 Hz high pass, 7 kHz low pass
mul("MLD", km("nzdry"), "NZ")
mul("MAC", km("fldry"), "FL")
st("Q0_0", 1)
filters("Q", [[(k(v), V_NONE) for v in biquad(30, True)],
              [(k(v), V_NONE) for v in biquad(7000, False)]])

# the plucked bass
EASE = kvec("ease", [1280, 160])          # towards a louder, a quieter level
load("LDX", ("in", "BPEAK"))
load("MLDX", ("in", "BFRAC"))
st("WANT", 1)
load("LDA", "BAQ")
st("T0", 1)
load("LDA", "WANT")
load("SUB", "T0")
st("T1", 0)
load("LDA", "BAQ")
mul("MAC", ("v", EASE, V_SIGN), "T1")
st("BAQ", 0)
st("AMP", 1)
FOLD = kvec("fold", [8192, 4096, 2048, 1024])
load("LDA", "BPH")
mul("MAC", ("v", FOLD, V_BASS), ("bstep",))
st("BPH", 0)
ins("LDPH")
load("LDA", ("tab", T_BASS, 0))
st("S0", 0)
load("LDA", ("tab", T_BASS, 1))
load("SUB", "S0")
st("D", 0)
load("LDX", ("in", "FRAC"))
mul("MLD", ONE, "S0")
load("MACX", "D")
st("V", 1)
load("LDX", "AMP")
load("MLDX", "V")
st("BASS", 1)

# the chorus's slow sine
load("LDA", "LFO")
load("ADD", "LFOSTEP")
st("LFO", 0)
ins("LDPH")
load("LDA", ("tab", T_SINE, 0))
st("SIN", 0)

DEPTH = round(0.003 * FS * 256 * ONE / (8192 * math.sqrt(2)) / 2)
for side, (name, bus) in enumerate((("L", "BL"), ("R", "BR"))):
    # filter input: soft bus, plus noise and samples where the setting says so
    load("LDA", bus)
    mul("MAC", km("nzin"), "NZ")
    mul("MAC", km("flin"), "FL")
    st(name + "0_0", 1)
    filters(name, [[(MODE_NAMES.index("s%dc%d" % (s, i)), V_MODE) for i in range(5)]
                   for s in range(3)])
    # chorus: the high notes join after the soft filter
    load("LDA", bus + "b")
    st("BB", 1)
    mul("MLD", ONE, name + "3_0")
    mul("MAC", km("bright"), "BB")
    ins("ST", src=CHOR, addr=side << 1, kf=1)
    st("CUR", 1)
    load("LDA", "CHBASE")
    for _ in range(2):
        mul("MAC", -DEPTH if side else DEPTH, "SIN")
    ins("SETD")
    load("LDA", ("chor", side, 0))
    st("CA", 0)
    load("LDA", ("chor", side, 1))
    load("SUB", "CA")
    st("CD", 0)
    load("LDX", ("in", "DF"))
    mul("MLD", ONE, "CA")
    load("MACX", "CD")
    st("W", 1)
    mul("MLD", km("dry"), "CUR")
    mul("MAC", km("wet"), "W")
    mul("MAC", km("bass"), "BASS")
    st("OUT%d" % side, 1)

# echo: two lines of 4560 at 24 kHz, a repeat left, then right, and so on
IN4 = round(0.42 / 4 * ONE)
FB = round(0.571 * ONE)
mul("MLD", IN4, "OUT0")
mul("MAC", IN4, "OUT1")
load("ADD", "ESQ")
st("ESQ", 0)
load("LDA", ("echo", 0))
st("EA", 3)
load("LDA", ("echo", 1))
st("EB", 3)
mov("ELc", "ELp", odd=1)
mov("ERc", "ERp", odd=1)
mov("EA", "ELc", odd=1)
mov("EB", "ERc", odd=1)
load("LDA", "ESQ")
mul("MAC", FB, "EB")
ins("ST", src=ECHO, addr=0, kf=1, odd=1)
mul("MLD", FB, "EA")
ins("ST", src=ECHO, addr=1, kf=1, odd=1)
load("LDA", "ZERO")
st("ESQ", 0, odd=1)

# output: even samples half way between the last two echo values
P0 = kvec("ph0", [ONE // 2, ONE])
P1 = kvec("ph1", [ONE // 2, 0])
for side, e in enumerate("LR"):
    mul("MLD", ("v", P0, V_PHASE), "E%sp" % e)
    mul("MAC", ("v", P1, V_PHASE), "E%sc" % e)
    st("E", 1)
    mul("MLD", ONE, "OUT%d" % side)
    mul("MAC", km("echo"), "E")
    mul("MAC", ONE, "Q2_0")
    st("PRE", 1)
    mul("MLD", km("gain"), "PRE")
    st("G", 1)
    load("LDX", ("in", "VOL"))
    load("MLDX", "G")
    ins("OUT", addr=side)
ins("END")


# ------------------------------------------------------------------ tables
def waves():
    def table(harm):
        p = sum(a * a for a in harm) / 2
        return [round(8192 / math.sqrt(p) * sum(
            a * math.sin(2 * math.pi * (i + 1) * (j + 0.5) / 1024) for i, a in enumerate(harm)))
            for j in range(512)]
    out = []
    for top in (63, 31, 15, 7, 3):
        out += table([1.0 / n if n % 2 else 0 for n in range(1, top + 1)])
    out += table([1])
    out += table([1, .42, .28, .14, .09, .05, .03, .02])
    out += table([1, .25, .08])
    out += table([1, 0, .45, 0, .22, 0, .12, 0])
    out += table([1, 0, .2])
    for j in range(512):                       # the bass: shaped, then clipped
        x = 2 * math.pi * (j + 0.5) / 1024
        v = math.sin(x) + .45 * math.sin(2 * x) + .22 * math.sin(3 * x)
        out.append(round(8192 * 1.25 * math.tanh(1.5 * v) / 1.2))
    assert len(out) == 11 * 512
    out += [0] * (6144 - len(out))
    for n in range(1024):                      # phase per sample / 2^14
        m = n or 1024
        out.append(0 if m < 6 else round(125000 / (FS * m) * 2 ** 32 / 16384))
    out += [0] * (8192 - len(out))
    return out


def write(name, words, bits, depth):
    assert len(words) <= depth, (name, len(words))
    digits = (bits + 3) // 4
    with open(os.path.join(RTL, name), "w") as f:
        for i in range(depth):
            v = words[i] if i < len(words) else 0
            assert -(1 << (bits - 1)) <= v < (1 << bits), (name, i, v)
            f.write("%0*x\n" % (digits, v & ((1 << bits) - 1)))


assert len(prog) <= 332, len(prog)             # 1000 clocks a sample
assert coef_next[0] <= 256, coef_next[0]
write("sound_prog.hex", prog, 36, 512)
write("sound_data.hex", data_init, 36, 512)
# in binary: the builder objects to 18 bit values written in hexadecimal
with open(os.path.join(RTL, "sound_coef.mem"), "w") as f:
    for v in coef:
        f.write(format(v & 0x3FFFF, "018b") + "\n")
with open(os.path.join(RTL, "sound_tab.mem"), "w") as f:
    for v in waves():
        assert -131072 <= v <= 131071
        f.write(format(v & 0x3FFFF, "018b") + "\n")
print("program %d instructions (%d clocks of 1000), %d variables, %d coefficients"
      % (len(prog), 3 * len(prog) + 3, len(data_init), coef_next[0]))
