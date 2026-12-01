#!/usr/bin/env python3
"""Writes the tables of the improved sound (rtl/sound.v and tools/sound_model.cpp
read the same files):

  rtl/sound_fir.mem   240 low-pass coefficients (18 bit, sum 2^19) for the
                      480.5 kHz -> 48.05 kHz step
  rtl/sound_wave.hex  four half cycles of 512 points (16 bit signed) of the
                      lead voice: bright (to 2 kHz) and mellow (above), then the
                      same two for "Hollow" (odd harmonics)
  rtl/sound_bass.hex  "Bass": a half cycle of the bass voice (Q14), then its soft
                      clip tanh(1.5 u) / 1.2 for u = 0 to 2 (Q15)

With --check, also prints the filter's response.
"""
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
RTL = os.path.join(HERE, "..", "rtl")

CLK = 28350000.0
FS_IN = CLK / 59          # 480.5 kHz
TAPS, CUTOFF, BETA = 240, 23000.0, 7.8


def bessel_i0(x):
    s = t = 1.0
    for k in range(1, 60):
        t *= (x / (2 * k)) ** 2
        s += t
    return s


def fir():
    h = []
    mid = (TAPS - 1) / 2
    for n in range(TAPS):
        t = n - mid
        x = 2 * CUTOFF / FS_IN
        sinc = x if t == 0 else math.sin(math.pi * x * t) / (math.pi * t)
        w = bessel_i0(BETA * math.sqrt(1 - (t / mid) ** 2)) / bessel_i0(BETA)
        h.append(sinc * w)
    total = sum(h)
    q = [int(round(v / total * (1 << 19))) for v in h]
    # make the sum exact, in the two middle taps (keeps symmetry)
    err = (1 << 19) - sum(q)
    q[TAPS // 2 - 1] += err // 2
    q[TAPS // 2] += err - err // 2
    return q


# The voice: harmonics of a sine that starts upwards at phase 0, like the
# square wave it stands in for.  The level (RMS) is that of the square wave the
# "Clean" path makes from the speaker bit: 9627 peak to peak, RMS 4814.
BRIGHT = [1.0, 0.42, 0.28, 0.14, 0.09, 0.05, 0.03, 0.02]
MELLOW = [1.0, 0.25, 0.08]
HOLLOW = [1.0, 0, 0.45, 0, 0.22, 0, 0.12, 0]
HOLLOW_MELLOW = [1.0, 0, 0.2]
RMS = 4814.0


def wave(amps):
    scale = RMS / math.sqrt(sum(a * a for a in amps) / 2)
    out = []
    for i in range(512):
        x = (i + 0.5) / 1024
        v = scale * sum(a * math.sin(2 * math.pi * (k + 1) * x) for k, a in enumerate(amps))
        out.append(int(round(v)))
    return out


def main():
    h = fir()
    # in binary: the builder objects to 18 bit values written in hexadecimal
    with open(os.path.join(RTL, "sound_fir.mem"), "w") as f:
        for i in range(256):
            f.write(format((h[i] if i < TAPS else 0) & 0x3FFFF, "018b") + "\n")
    w = wave(BRIGHT) + wave(MELLOW) + wave(HOLLOW) + wave(HOLLOW_MELLOW)
    with open(os.path.join(RTL, "sound_wave.hex"), "w") as f:
        for v in w:
            f.write("%04x\n" % (v & 0xFFFF))
    bass = [int(round(16384 * sum(a * math.sin(2 * math.pi * (k + 1) * (i + 0.5) / 1024)
                                  for k, a in enumerate((1.0, 0.45, 0.22))))) for i in range(512)]
    clip = [int(round(32768 * math.tanh(1.5 * i / 256) / 1.2)) for i in range(512)]
    with open(os.path.join(RTL, "sound_bass.hex"), "w") as f:
        for v in bass + clip:
            f.write("%04x\n" % (v & 0xFFFF))
    print("fir: sum %d, largest %d; wave peak %d" % (sum(h), max(h), max(map(abs, w))))
    if "--check" in sys.argv:
        def db(freq):
            re = sum(c * math.cos(2 * math.pi * freq / FS_IN * n) for n, c in enumerate(h))
            im = sum(c * math.sin(2 * math.pi * freq / FS_IN * n) for n, c in enumerate(h))
            fir_g = math.hypot(re, im) / (1 << 19)
            x = math.pi * freq / CLK
            cic = abs(math.sin(59 * x) / (59 * math.sin(x))) ** 3 if freq else 1.0
            return 20 * math.log10(fir_g * cic + 1e-12)
        for f in (100, 1000, 5000, 10000, 15000, 18000, 20000, 22000, 24000):
            print("  %6d Hz %7.2f dB" % (f, db(f)))
        # everything that can fold into 0..20 kHz of the 48.05 kHz output
        fs_out = CLK / 590
        worst = max(db(f) for f in range(int(fs_out - 20000), int(CLK / 2), 97)
                    if min(f % fs_out, fs_out - f % fs_out) <= 20000) \
            if "--full" in sys.argv else \
            max(db(f) for f in range(int(fs_out - 20000), 2000000, 53)
                if min(f % fs_out, fs_out - f % fs_out) <= 20000)
        print("  worst gain of anything folding below 20 kHz: %.1f dB" % worst)


main()
