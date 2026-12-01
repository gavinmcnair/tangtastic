#!/usr/bin/env python3
"""Records Donkey Kong's jump and stomp sounds from the MAME installed on this
computer, for the two effects the core cannot make itself.

    make_dk_samples.py ROMDIR OUTFILE

MAME computes these sounds from a model of the board's circuits; nothing is
downloaded. The script runs the user's dkong set without a window or sound
output, lets the silent part of the attract mode run, triggers one effect at a
time by writing the sound latch as the game does, records MAME's sound, and
writes the two effects as the core wants them: 8 KB for the jump and 6 KB for
the stomp, 11025 Hz, unsigned 8 bit (0x80 is silence). Put the result into the
game file with make_arc.py --samples.

Standard library only.
"""
import array
import os
import pathlib
import subprocess
import sys
import tempfile
import wave

RATE = 11025
# effect: (sound latch address, bytes of the core's sample player, room)
EFFECTS = {"jump": (0x7d01, 0x1e20, 0x2000), "stomp": (0x7d02, 0x1750, 0x1800)}
TRIGGER = 600          # frame: the attract mode is quiet here
REFRESH = 60.606061

LUA = """
local address = tonumber(os.getenv("DK_LATCH"))
local trigger = tonumber(os.getenv("DK_FRAME"))
local frame = 0
dk_subscription = emu.add_machine_frame_notifier(function()
    frame = frame + 1
    local space = manager.machine.devices[":maincpu"].spaces["program"]
    if address ~= 0 and frame >= trigger and frame < trigger + 3 then
        space:write_u8(address, 1)
    elseif frame == trigger + 3 and address ~= 0 then
        space:write_u8(address, 0)
    end
end)
"""


def record(romdir, work, latch):
    script = work / "poke.lua"
    script.write_text(LUA)
    out = work / f"latch{latch:04x}.wav"
    env = dict(os.environ, SDL_VIDEODRIVER="dummy", SDL_VIDEO_DRIVER="dummy",
               DK_LATCH=str(latch), DK_FRAME=str(TRIGGER))
    command = ["mame", "dkong", "-rompath", str(romdir), "-noreadconfig",
               "-skip_gameinfo", "-video", "none", "-sound", "none", "-nothrottle",
               "-seconds_to_run", "14", "-wavwrite", str(out), "-autoboot_delay", "0",
               "-autoboot_script", str(script)]
    for option in ("cfg", "nvram", "snapshot", "diff", "comment", "state", "input"):
        command += [f"-{option}_directory", str(work / option)]
    command += ["-homepath", str(work)]
    done = subprocess.run(command, env=env, cwd=work, capture_output=True, text=True)
    if done.returncode or not out.is_file():
        sys.exit("MAME failed:\n" + done.stdout + done.stderr)
    w = wave.open(str(out), "rb")
    assert w.getsampwidth() == 2
    samples = array.array("h", w.readframes(w.getnframes()))
    return samples[0::w.getnchannels()], w.getframerate()


def resample(samples, rate, count):
    """count samples at RATE, each the mean of the source span it covers"""
    step = rate / RATE
    out = []
    for i in range(count):
        a, b = i * step, (i + 1) * step
        total, k = 0.0, int(a)
        while k < b:
            weight = min(b, k + 1) - max(a, k)
            total += weight * (samples[k] if k < len(samples) else 0)
            k += 1
        out.append(total / step)
    return out


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    romdir = pathlib.Path(sys.argv[1]).resolve()
    target = pathlib.Path(sys.argv[2])
    result = bytearray()
    target.parent.mkdir(parents=True, exist_ok=True)
    # MAME's scratch files go beside the result, not into the system's folders
    with tempfile.TemporaryDirectory(dir=target.parent.resolve()) as folder:
        work = pathlib.Path(folder)
        silent, rate = record(romdir, work, 0)
        pieces = {}
        for name, (latch, length, room) in EFFECTS.items():
            samples, rate = record(romdir, work, latch)
            # what the poke added: the difference from the run without it
            added = [a - b for a, b in zip(samples, silent)]
            start = int((TRIGGER - 6) / REFRESH * rate)
            threshold = 200
            onset = next((i for i in range(start, len(added))
                          if abs(added[i]) > threshold), None)
            if onset is None:
                sys.exit(f"{name}: writing {latch:04x} made no sound")
            pieces[name] = (resample(added[onset:], rate, length), onset / rate)
    # one factor for both, so that they keep MAME's balance: the louder one
    # nearly fills the 8 bits
    peaks = {n: max(abs(v) for v in p) for n, (p, _) in pieces.items()}
    scale = 110.0 / max(peaks.values())
    for name, (latch, length, room) in EFFECTS.items():
        piece, begins = pieces[name]
        data = bytearray(max(0, min(255, int(round(128 + v * scale)))) for v in piece)
        # fade the last 5 ms, so that the end does not click
        fade = RATE // 200
        for i in range(fade):
            at = len(data) - fade + i
            data[at] = int(round(128 + (data[at] - 128) * (1 - i / fade)))
        data += bytes([128]) * (room - len(data))
        result += data
        loud = [i for i, v in enumerate(piece) if abs(v) > peaks[name] * 0.05]
        print(f"{name}: begins {begins:.3f} s, peak {peaks[name]:.0f} of MAME's output "
              f"({peaks[name] * scale:.0f} of 127), audible for "
              f"{loud[-1] / RATE:.2f} s of {length / RATE:.2f} s")
    target.write_bytes(result)
    print(f"{target}: {len(result)} bytes")


if __name__ == "__main__":
    main()
