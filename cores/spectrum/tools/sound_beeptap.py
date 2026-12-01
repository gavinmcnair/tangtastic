#!/usr/bin/env python3
"""sound_beeptap.py OUT.tap [--short]: a 48K BASIC program of BEEPs, run when loaded.
(--short: four seconds of it, for the whole-core simulation.)

Used for the sound captures (tools/sound_capture.sh): a scale, a one-voice tune,
very low and very high notes, and a fast run of short notes.
"""
import math
import sys

BEEP, REM = 0xD7, 0xEA


def number(v):
    """ASCII digits followed by the ROM's hidden 5-byte form."""
    text = ("%g" % v).replace("0.", ".")
    if v == int(v) and -65535 <= v <= 65535:
        n = int(v) & 0xFFFF
        five = [0, 0xFF if v < 0 else 0, n & 255, n >> 8, 0]
    else:
        m, e = math.frexp(abs(v))
        mant = int(round(m * (1 << 32)))
        if mant == 1 << 32:
            mant, e = 1 << 31, e + 1
        b = mant.to_bytes(4, "big")
        five = [e + 128, (b[0] & 0x7F) | (0x80 if v < 0 else 0), b[1], b[2], b[3]]
    return text.encode() + bytes([0x0E] + five)


def line(num, statements):
    body = b":".join(statements) + b"\r"
    return num.to_bytes(2, "big") + len(body).to_bytes(2, "little") + body


def beep(d, p):
    return bytes([BEEP]) + number(d) + b"," + number(p)


def block(flag, data):
    raw = bytes([flag]) + data
    c = 0
    for x in raw:
        c ^= x
    raw += bytes([c])
    return len(raw).to_bytes(2, "little") + raw


scale = [(0.3, p) for p in (0, 2, 4, 5, 7, 9, 11, 12)]
q = 0.35
tune = [(q, p) for p in (0, 2, 4, 0, 0, 2, 4, 0, 4, 5)] + [(2 * q, 7), (q, 4), (q, 5), (2 * q, 7)]
tune += [(q / 2, p) for p in (7, 9, 7, 5)] + [(q, 4), (q, 0)]
tune += [(q / 2, p) for p in (7, 9, 7, 5)] + [(q, 4), (q, 0)]
tune += [(q, 0), (q, -5), (2 * q, 0)]
extremes = [(0.5, -36), (0.5, -24), (0.5, -12), (0.4, 24), (0.4, 36), (0.4, 48)]
runs = [(0.05, p) for p in range(-6, 19, 2)] + [(0.02, p) for p in range(18, -7, -1)]

if "--short" in sys.argv:
    scale = [(0.25, p) for p in (0, 4, 7, 12)]
    tune = [(0.1, p) for p in (7, 9, 7, 5, 4, 0)]
    extremes = [(0.3, -24), (0.2, 36)]
    runs = [(0.02, p) for p in range(0, 12, 2)]

prog = b""
num = 10
for group in (scale, tune, extremes, runs):
    for i in range(0, len(group), 4):
        prog += line(num, [beep(d, p) for d, p in group[i:i + 4]])
        num += 10
    # a second of quiet between the parts
    prog += line(num, [bytes([0xF2]) + number(50)])       # PAUSE 50
    num += 10

name = b"beeps     "
header = bytes([0]) + name + len(prog).to_bytes(2, "little") + (10).to_bytes(2, "little") \
    + len(prog).to_bytes(2, "little")
open(sys.argv[1], "wb").write(block(0x00, header) + block(0xFF, prog))
print(len(prog), "bytes of BASIC")
