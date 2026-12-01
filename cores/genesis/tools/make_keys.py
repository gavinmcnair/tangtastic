#!/usr/bin/env python3
"""Writes the games' button scripts, sim/keys/NAME.txt (blind: fixed frames).
The Micro Machines ones were worked out against MAME."""
import pathlib

out = pathlib.Path(__file__).resolve().parent.parent / "sim/keys"
RIGHT, LEFT, DOWN, UP, A, B, C, START = 1, 2, 4, 8, 0x10, 0x20, 0x40, 0x80


def press(at, mask, hold=6):
    return [(at, mask), (at + hold, 0)]


def write(name, comment, events):
    with open(out / (name + ".txt"), "w") as f:
        f.write("# %s\n# frame pad1 pad2 (hex: 01 right 02 left 04 down 08 up "
                "10 A 20 B 40 C 80 Start)\n" % comment)
        for frame, pad in sorted(events):
            f.write("%d %03x 000\n" % (frame, pad))


def run_and_jump(start, end):
    ev = []
    for t in range(start, end, 200):
        ev += [(t, RIGHT), (t + 70, RIGHT | A), (t + 90, RIGHT), (t + 160, LEFT),
               (t + 175, 0), (t + 180, RIGHT)]
    return ev


# Sonic 2's title comes up later: Start once it is there, on "1 player"
for name, starts, play, end in (("sonic1", [260, 560], 900, 1800),
                                ("sonic2", [300, 1000], 1400, 2400)):
    ev = []
    for s in starts:
        ev += press(s, START)
    write(name, "Start through the title screens, then run right and jump", ev + run_and_jump(play, end))

# an earlier script which happens to start Sonic 2's two player race: split
# screen, which the console draws interlaced
write("sonic2vs", "reaches Sonic 2's split screen two player race",
      press(300, START) + press(800, START) + run_and_jump(1200, 1700))

# Sonic 3: Data Select, one step right to save slot 1, Start
ev = press(330, START) + press(620, START) + press(900, RIGHT) + press(960, START) + press(1040, START)
write("sonic3", "Start to Data Select, take save slot 1, then run right and jump",
      ev + run_and_jump(1900, 2800))


def drive(start, end):
    ev = []
    for t in range(start, end, 120):
        ev += [(t, B), (t + 50, B | RIGHT), (t + 62, B), (t + 90, B | LEFT), (t + 102, B)]
    return ev


def menus(first, until, step, sequence):
    ev = []
    for i, t in enumerate(range(first, until, step)):
        ev += press(t, sequence[i % len(sequence)])
    return ev


# Micro Machines: Start past the logos; hold left and confirm for "one player",
# then confirm the drivers without a direction
ev = press(330, START)
for i, t in enumerate(range(540, 1200, 90)):
    button = [A, B, START, C][i % 4]
    ev += [(t, LEFT), (t + 20, LEFT | button), (t + 28, LEFT), (t + 40, 0)]
for i, t in enumerate(range(1300, 1900, 80)):
    # no Start once a race may have begun: it pauses
    ev += press(t, [START, B, A, C][i % 4] if t < 1650 else [A, B, C][i % 3])
write("micro", "Start, point left and confirm, choose drivers, drive", ev + drive(2060, 2600))

# Micro Machines 2 and 96: Start confirms everywhere; Up before the second one on
# the driver screen answers "Change name?" with No
ev = press(330, START) + menus(700, 1300, 80, [START, B, B, C])
ev += press(1400, START) + press(1600, UP) + press(1660, START)
for t in range(1800, 2100, 130):      # a later Start would pause the race
    ev += press(t, START)
for name in ("micro2", "micro96"):
    write(name, "confirm through the menus (no name change), then drive", ev + drive(2360, 3000))
print("scripts written to", out)
