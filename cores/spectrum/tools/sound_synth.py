#!/usr/bin/env python3
"""sound_synth.py OUTDIR: made-up speaker data (not from any game) for the cases
the captures do not hold, in the format of tools/sound_capture.lua.  Each file
is a few seconds of one trick of 48K sound routines; Rich should lock on the
"lock_" files and stay out of the way on the "nolock_" ones.
"""
import math
import random
import sys

F = 3500000


def write(path, samples):
    """samples: iterable of (T-state, ear, mic, tape), any change"""
    last = None
    with open(path, "w") as f:
        for t, e, m, p in samples:
            if (e, m, p) != last:
                f.write("%d %d %d %d\n" % (t, e, m, p))
                last = (e, m, p)


def grid(secs, step, fn):
    """one value every `step` T-states: fn(t) -> ear or (ear, mic, tape)"""
    for t in range(0, int(secs * F), step):
        v = fn(t)
        if not isinstance(v, tuple):
            v = (v, 0, 0)
        yield (t,) + v


def square(t, freq, duty=0.5):
    return 1 if (t * freq / F) % 1.0 < duty else 0


def melody(t, notes, length):
    return notes[int(t / F / length) % len(notes)]


def main():
    out = sys.argv[1] + "/"
    rng = random.Random(1)
    a = [262, 330, 392, 523, 392, 330]
    b = [131, 165, 175, 196, 175, 147]

    # one voice, narrow pulses (many games' timbre)
    write(out + "lock_narrow.txt", grid(3, 16, lambda t: square(t, melody(t, a, .4), .125)))
    # one voice with the mic bit toggled together with the speaker bit
    write(out + "lock_earmic.txt", grid(3, 16, lambda t: (square(t, melody(t, a, .4)),) * 2 + (0,)))
    # two voices: narrow pulses of each ORed together
    write(out + "nolock_two_pulse.txt", grid(
        3, 24, lambda t: square(t, melody(t, a, .4), .08) | square(t, melody(t, b, .6) * 1.003, .08)))
    # two voices taking turns, 220 T each
    write(out + "nolock_two_slices.txt", grid(
        3, 220, lambda t: square(t, melody(t, a, .4), .5) if (t // 220) & 1
        else square(t, melody(t, b, .6) * 1.003, .5)))
    # two voices XORed
    write(out + "nolock_two_xor.txt", grid(
        3, 24, lambda t: square(t, melody(t, a, .4)) ^ square(t, melody(t, b, .6) * 1.003)))
    # noise: a new random level every 300 T
    write(out + "nolock_noise.txt", grid(2, 300, lambda t: rng.getrandbits(1)))
    # drums over a tune: 40 ms of noise four times a second
    write(out + "mixed_drums.txt", grid(
        3, 48, lambda t: rng.getrandbits(1) if (t / F * 4) % 1.0 < .16
        else square(t, melody(t, a, .4))))
    # sampled sound as pulse widths on a carrier: 11 kHz, then 4 kHz
    for name, carrier in (("nolock_sample_11k.txt", 11000), ("nolock_sample_4k.txt", 4000)):
        def pwm(t, carrier=carrier):
            n = int(t * carrier / F) * F / carrier
            v = .5 + .35 * math.sin(2 * math.pi * 300 * n / F) * math.sin(2 * math.pi * 3 * n / F + .7)
            return square(t, carrier, v)
        write(out + name, grid(3, 12, pwm))
    # a fast sweep (a jump or a shot): each period 3 % shorter than the last
    def sweep():
        t, p, e = 0, 12000.0, 0
        while t < 2 * F:
            yield (int(t), 1, 0, 0)
            yield (int(t + p / 2), 0, 0, 0)
            t += p
            p *= 0.97
            if p < 1500:
                p, t = 12000.0, t + F // 10
    write(out + "nolock_sweep.txt", sweep())
    # tape-like: the tape input toggling in pilot and data pulses
    def tape():
        t, v = 0, 0
        while t < 2 * F:
            t += 2168 if t < F else rng.choice((855, 1710))
            v ^= 1
            yield (t, 0, 0, v)
    write(out + "nolock_tape.txt", tape())
    # the mic bit rattling on its own over a held note
    write(out + "nolock_mic.txt", grid(
        2, 16, lambda t: (square(t, 440), square(t, 1033), 0)))


main()
