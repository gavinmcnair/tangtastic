#!/usr/bin/env python3
"""Makes deploy/Uzebox/disk (what the menu lists) and deploy/Uzebox/LICENCES.txt
from games/manifest.json. A game with data files becomes a card image holding
the game and its files; the others stay .uze files."""
import hashlib
import json
import pathlib
import shutil
import sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import mkfat

root = pathlib.Path(__file__).resolve().parent.parent
games = json.loads((root / "games/manifest.json").read_text())
disk = root / "deploy/Uzebox/disk"
shutil.rmtree(disk, ignore_errors=True)
disk.mkdir(parents=True)
lines = ["Uzebox for the Tang Nano 20K",
         "",
         "The core (boot.core) is a port of UzeTang, github.com/danboid/UzeTang",
         "(commit 8a326962f14b), GPL version 3 or later, with changes for this system.",
         "It contains hdl-util/hdmi (MIT or Apache 2.0, Sameer Puri), SD and SPI modules",
         "of the MiSTle project, and, in its program memory, Bootloader5 of the Uzebox",
         "project (GPL version 3, source in github.com/Uzebox/uzebox, demos/Bootloader5).",
         "",
         "Games in disk/. All are free homebrew; each keeps its own licence.",
         "Licence texts are in licences/. Sources: at the repositories named below,",
         "and in the Uzebox repository https://github.com/Uzebox/uzebox.", ""]
for entry in games:
    name = entry["name"]
    folder = root / "games" / name
    blob = (folder / "game.uze").read_bytes()
    if hashlib.sha256(blob).hexdigest() != entry["sha256"]:
        raise SystemExit(f"{name}: games/{name}/game.uze has changed")
    if entry["data"]:
        files = [("GAME.UZE", blob)] + [(f, (folder / f).read_bytes()) for f in entry["data"]]
        target = disk / f"{name}.img"
        target.write_bytes(mkfat.build(files))
    else:
        target = disk / f"{name}.uze"
        target.write_bytes(blob)
    lines += [f"{target.name}", f"  author:   {entry['author']}",
              f"  licence:  {entry['licence']}", f"  evidence: {entry['evidence']}",
              f"  file:     {entry['file_from']}"]
    if entry["note"]:
        lines.append(f"  note:     {entry['note']}")
    if entry["data"]:
        lines.append(f"  card image of the game and {', '.join(entry['data'])}")
    lines.append("")
(root / "deploy/Uzebox/LICENCES.txt").write_text("\n".join(lines))
shutil.rmtree(root / "deploy/Uzebox/licences", ignore_errors=True)
shutil.copytree(root / "games/licences", root / "deploy/Uzebox/licences")
for f in (root / "deploy/licences").iterdir():
    shutil.copyfile(f, root / "deploy/Uzebox/licences" / f.name)
print(f"{len(games)} games in {disk.relative_to(root)}")
