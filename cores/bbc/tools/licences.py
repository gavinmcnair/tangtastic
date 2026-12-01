#!/usr/bin/env python3
"""Writes LICENCES.md: what licence each file that goes into the build states
in its own header (neither upstream nor MiSTle's repositories have one that
covers everything). A reading aid, not legal advice: check a file itself before
relying on its line."""
import pathlib
import re

root = pathlib.Path(__file__).resolve().parent.parent
script = (root / "build.tcl").read_text()
upstream = re.search(r"foreach f \{(.*?)\n\}", script, re.S).group(1).split()
others = [m for m in re.findall(r"^add_file (\.\./\S+)", script, re.M)]


def classify(path):
    head = "\n".join(path.read_text(errors="replace").splitlines()[:120])
    low = head.lower()
    holder = re.findall(r"(?:copyright|\(c\))[ :\t]*(?:\(c\))?\s*([^\n]*)", head, re.I)
    holder = "; ".join(dict.fromkeys(h.strip(" -/*.") for h in holder
                                     if re.search(r"[A-Za-z]{3}", h) and
                                     not re.search(r"notice|holder|owner", h, re.I)))[:90]
    if "non-commercial use" in low and "redistributions" in low:
        kind = "BSD style, non-commercial use only"
    elif "non-commercial" in low:
        kind = "non-commercial use only (author's note)"
    elif "lesser general public" in low:
        kind = "GNU LGPL"
    elif "general public license" in low or "general public licence" in low:
        kind = "GNU GPL"
    elif "3-clause bsd" in low or ("redistributions of source code" in low):
        kind = "BSD style"
    elif "mit license" in low or "permission is hereby granted, free of charge" in low:
        kind = "MIT"
    elif "all rights reserved" in low:
        kind = "all rights reserved, no licence given"
    elif holder:
        kind = "copyright notice, no licence given"
    else:
        kind = "nothing stated"
    return kind, holder


# upstream files built from a patched copy in gen/ (tools/patch_upstream.sh)
patched = {}
for patch in sorted((root / "patches").glob("*.patch")):
    for name in re.findall(r"^\+\+\+ b/(\S+)", patch.read_text(errors="replace"), re.M):
        patched[name] = patch.name
upstream += [n for n in patched if n not in upstream]

rows = []
for name in upstream:
    rows.append((name, *classify(root / "upstream" / name)))
ref_rows = [(name.replace("../", ""), *classify(root / name)) for name in others]

out = ["# Licences of the files in the build", "",
       "Made by `tools/licences.py` from each file's own first 120 lines.",
       "Neither BeebFpga (commit in `setup.sh`) nor the MiSTeryNano and NanoMig",
       "submodules have a licence at their root that covers these files.", "",
       "**The whole is not freely redistributable**: the core, keyboard, video",
       "and 6845 files allow non-commercial use only, the HDMI encoder likewise,",
       "several files state nothing, GPL and non-commercial terms are mixed, and",
       "the ROMs are Acorn's and others' copyrights (below). Keep it for personal",
       "use unless each point is cleared.", "",
       "## Upstream BeebFpga", "", "| File | Stated terms | Holder named |",
       "|---|---|---|"]
out += [f"| `{n}`{f' (changed: `patches/{patched[n]}`)' if n in patched else ''} | {k} | {h} |"
        for n, k, h in rows]
out += ["", "## Project submodules (refs/)", "",
        "| File | Stated terms | Holder named |", "|---|---|---|"]
out += [f"| `{n}` | {k} | {h} |" for n, k, h in ref_rows]
out += ["", "## This project's files", "",
        "`rtl/*.v`, `sim/`, `tools/` were written for this project. "
        "`rtl/bbc_tang_top.vhd` and `rtl/bbc_mem.vhd` are cut down from upstream's "
        "`bbc_micro_tang20k.vhd` (BSD style, non-commercial; Beesley, Banks, "
        "Stirling) and `mem_tang_20k.vhd` (no header; the controller it uses is "
        "MIT), so they carry upstream's terms. `rtl/bbc_video.v` follows the HDMI "
        "timing in `bbc_micro_core.vhd` (BSD style, non-commercial). "
        "`rtl/bbc_keyboard.v` follows the matrix of `keyboard.vhd` (the same "
        "terms). The wake-up sequence in `rtl/bbc_rom_loader.v` is that of "
        "`loader/rtl/flash.v`.", "",
        "## ROMs (all from upstream's `roms/`, combined by its own script)", "",
        "| Slot | File | Origin |", "|---|---|---|",
        "| 4 | `bbcb/os12.rom` | Acorn OS 1.20, Acorn copyright |",
        "| 7 | `tube/tube120.rom` | Acorn 6502 Tube ROM, Acorn copyright |",
        "| 8 | `bbcb/MMFS/M/SWMMFS.rom` | MMFS 1.61 (Martin Mather, David Banks and "
        "others), contains code from Acorn DFS; its repository has no licence file |",
        "| 14 | `bbcb/ram_master_v6.rom` | sideways RAM utility, no licence stated |",
        "| 15 | `bbcb/basic2.rom` | BBC BASIC II, Acorn copyright |", "",
        "`rtl` also takes the upstream VHDL ROM tables (character generator, tube "
        "ROM `tuberom_65c102.vhd`, filter coefficients) into the bitstream.", "",
        "The disc images in `deploy/BBC Micro/disk/` named `Upstream ...` are "
        "upstream's `test/local` programs (no licence stated); the others are ours."]
(root / "LICENCES.md").write_text("\n".join(out) + "\n")
print(f"LICENCES.md: {len(rows) + len(ref_rows)} files")
