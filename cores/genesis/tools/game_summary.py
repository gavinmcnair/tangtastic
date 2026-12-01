#!/usr/bin/env python3
"""One line per game run in sim/out/games: how far it ran and what the bench saw."""
import pathlib
import re

root = pathlib.Path(__file__).resolve().parent.parent / "sim/out/games"
for log in sorted(root.glob("*/run.log")):
    text = log.read_text(errors="replace")
    frames = re.findall(r"^frame +(\d+):.*save RAM writes (\d+).*sdram faults (\d+), card faults (\d+)",
                        text, re.M)
    done = re.search(r"^done: (\d+) frames, console starts (\d+), (\d+) sound changes, (\d+) save RAM writes.*failures (\d+)",
                     text, re.M)
    save = re.search(r"^save: .*?(\d+) bytes of the file differ", text, re.M)
    head = re.search(r"^header: (.*)$", text, re.M)
    fails = [l for l in text.splitlines() if l.startswith("FAIL")]
    last = frames[-1] if frames else ("0", "0", "0", "0")
    print("%-8s frame %s%s, save RAM writes %s, SDRAM faults %s, card faults %s, sound changes %s, "
          "save file differs %s, failures %s"
          % (log.parent.name, last[0], " (finished)" if done else " (running)",
             done[4] if done else last[1], last[2], last[3], done[3] if done else "-",
             save[1] if save else "-", done[5] if done else len(fails)))
    if head:
        print("         " + head[1])
    for f in fails[:3]:
        print("         " + f)
