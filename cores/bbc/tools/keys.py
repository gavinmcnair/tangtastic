#!/usr/bin/env python3
"""Turns a script of things to type into the file sim/tb_beeb.v reads:
the USB keys a person at the Companion's keyboard would press.

    keys.py script.txt keys.lst

Script lines: "type <text>" (typed and followed by RETURN), "wait <cycles>",
"key <usage in hex>", "break", "shiftbreak", "mount" (the Companion puts the disc in drive 0). BBC characters sit on the keys the Beeb put them on, so
the table below is also the keyboard map the README gives."""
import sys

# BBC key (unshifted, shifted) -> USB usage
KEYS = {
    "1!": 0x1e, '2"': 0x1f, "3#": 0x20, "4$": 0x21, "5%": 0x22, "6&": 0x23,
    "7'": 0x24, "8(": 0x25, "9)": 0x26, "0": 0x27, "-=": 0x2d, "^~": 0x2e,
    "_£": 0x31, "@": 0x35, "[{": 0x2f, "]}": 0x30, ";+": 0x33,
    ":*": 0x34, ",<": 0x36, ".>": 0x37, "/?": 0x38, "\\|": 0x64, " ": 0x2c,
}
table = {}
for pair, usage in KEYS.items():
    table[pair[0]] = (usage, 0)
    if len(pair) > 1:
        table[pair[1]] = (usage, 1)
for i, letter in enumerate("ABCDEFGHIJKLMNOPQRSTUVWXYZ"):
    table[letter] = (0x04 + i, 0)        # CAPS LOCK is on after a start


def main():
    out = []
    for line in open(sys.argv[1]).read().splitlines():
        word, _, rest = line.partition(" ")
        if word == "type":
            for c in rest:
                usage, shift = table[c.upper()]
                out.append(f"k {usage:02x} {shift}")
            out.append("k 28 0")
        elif word == "wait":
            out.append(f"w {int(rest)}")
        elif word == "break":
            out.append("break 0")
        elif word == "shiftbreak":
            out.append("break 1")
        elif word == "mount":
            out.append("mount")
        elif word == "key":                      # one key, as a USB usage
            out.append(f"k {int(rest, 16):02x} 0")
        elif word and not word.startswith("#"):
            sys.exit(f"unknown line: {line}")
    open(sys.argv[2], "w").write("\n".join(out) + "\n")


if __name__ == "__main__":
    main()
