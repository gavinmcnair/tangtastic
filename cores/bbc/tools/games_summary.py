#!/usr/bin/env python3
"""One line a disc from sim/run_games.sh's results. A disc passes if the run
finished, every byte it read was the file's, nothing went wrong in the card or
the Pico model, the processor met no unknown instruction, it read further than
the catalogue and !BOOT, and no filing system complaint was printed."""
import pathlib
import re
import sys

BAD = ("fault", "Disk full", "Bad program", "not found", "Card?", "No disc",
       "not formatted", "Card format", "read only")
failed = 0
for run in sorted(pathlib.Path(sys.argv[1]).glob("*.run")):
    log = run.read_text(errors="replace")
    text = run.with_suffix(".txt")
    text = text.read_bytes().decode("latin1") if text.exists() else ""

    def value(name):
        m = re.search(rf"^RESULT.*\b{name} (\d+)", log, re.M)
        return int(m.group(1)) if m else -1

    problems = []
    if "SIMULATION FINISHED" not in log:
        problems.append("did not finish")
    if value("unknown") != 0:
        problems.append("unknown instruction")
    if value("data_wrong") != 0:
        problems.append("wrong data")
    if value("card_faults") != 0 or value("pico_faults") != 0:
        problems.append("card or Pico fault")
    if value("blocks") < 8:
        problems.append(f"only {value('blocks')} blocks read")
    problems += [f"'{w}' printed" for w in BAD if w.lower() in text.lower()]
    failed += bool(problems)
    print(f"{'FAIL' if problems else 'ok  '}  {run.stem}: {value('blocks')} blocks read "
          f"(up to block {value('highest')}), {value('data_bytes')} bytes checked, "
          f"last read at {value('last_at') / 2e6:.1f} s, "
          f"{value('cycles') / 2e6:.1f} s of Beeb time"
          + (": " + ", ".join(problems) if problems else ""))
print("ALL DISCS PASSED" if not failed else f"{failed} DISCS NEED A LOOK")
