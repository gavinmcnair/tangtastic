#!/usr/bin/env python3
"""Says how to start the game on a CPC disk image, from its directory.

  cpc_start.py GAME.dsk [more.dsk ...]

For each disk: the format, the files, the command to type at the CPC's prompt,
and the file name that would make the proposed Pico firmware type it
(porting notes). It reads only; the guess follows the usual conventions
and is not proof that the game runs.
"""
import re
import sys
from pathlib import Path


def read_disk(path):
    d = Path(path).read_bytes()
    if d[:8] == b"EXTENDED":
        extended = True
    elif d[:8] == b"MV - CPC":
        extended = False
    else:
        raise ValueError("not a CPC .dsk image")
    offset, sectors = 256, {}
    for t in range(d[48] * d[49]):
        size = d[52 + t] * 256 if extended else d[50] | d[51] << 8
        if not size:
            continue
        info = d[offset:offset + 256]
        if info[:10] != b"Track-Info":
            raise ValueError(f"track {t} has no header")
        at = offset + 256
        for s in range(info[21]):
            e = info[24 + 8 * s: 32 + 8 * s]
            length = (e[6] | e[7] << 8) if extended else 128 << info[20]
            sectors[(info[16], info[17], e[2])] = d[at:at + length]
            at += length
        offset += size
    return d[48], d[49], sectors


def look(path):
    tracks, sides, sectors = read_disk(path)
    first = min((r for (t, h, r) in sectors if t == 0 and h == 0), default=None)
    layout = {0xC1: ("data", 0), 0x41: ("system (CP/M)", 2), 0x01: ("IBM", 1)}.get(first)
    result = {"tracks": tracks, "sides": sides, "format": None, "files": [], "command": None,
              "why": "", "boot": False}
    if not layout:
        result["why"] = "no standard directory: the disk's own instructions are needed"
        return result
    result["format"], directory_track = layout
    boot = sectors.get((0, 0, 0x41), b"")
    result["boot"] = first == 0x41 and len(set(boot[:512])) > 1
    entries = b"".join(sectors.get((directory_track, 0, first + i), b"\xe5" * 512)[:512]
                       for i in range(4))
    files = {}
    for i in range(0, len(entries), 32):
        e = entries[i:i + 32]
        if len(e) < 32 or e[0] != 0:          # user 0 only
            continue
        name = bytes(c & 0x7F for c in e[1:9]).decode("latin1").rstrip()
        kind = bytes(c & 0x7F for c in e[9:12]).decode("latin1").rstrip()
        if not name or not all(32 < ord(c) < 127 for c in name + kind):
            continue
        files.setdefault((name, kind), bool(e[10] & 0x80))      # hidden ("system") file
    result["files"] = [(f"{n}.{k}" if k else n, hidden) for (n, k), hidden in files.items()]

    typable = re.compile(r"^[A-Z0-9!#$&'()_\-]{1,8}$")
    visible = [(n, k) for (n, k), hidden in files.items() if not hidden]
    runnable = [(n, k) for (n, k) in files if k in ("", "BAS", "BIN") and typable.match(n)]
    for wanted in ("DISC", "DISK"):
        if any(n == wanted and k in ("", "BAS", "BIN") for n, k in files):
            result["command"] = f'run"{wanted.lower()}'
            result["why"] = f"the usual name of a disk's loader, {wanted}, is on it"
            return result
    for group, why in ((visible, "the only program not hidden"), (runnable, "the only program")):
        names = sorted({n for n, k in group if k in ("", "BAS", "BIN") and typable.match(n)})
        if len(names) == 1:
            result["command"] = f'run"{names[0].lower()}'
            result["why"] = why
            return result
    if result["boot"] and not runnable:
        result["command"] = "|cpm"
        result["why"] = "a system disk with a boot sector and no programs in the directory"
        return result
    basics = sorted(n for n, k in runnable if k == "BAS")
    result["why"] = ("several candidates: try " +
                     ", ".join(f'run"{n.lower()}' for n in (basics or sorted({n for n, k in runnable}))[:6])
                     + (" or |cpm" if result["boot"] else ""))
    return result


def tagged(name, command):
    stem = re.sub(r"\.dsk$", "", name, flags=re.I)
    tag = "[cpm]" if command == "|cpm" else f"[run={command[4:]}]"
    return f"{stem} {tag}.dsk"


def main(paths):
    for path in paths:
        print(Path(path).name)
        try:
            r = look(path)
        except (OSError, ValueError, IndexError) as error:
            print(f"  cannot read it: {error}")
            continue
        print(f"  {r['tracks']} tracks, {r['sides']} side(s), format {r['format'] or 'unknown'}")
        if r["files"]:
            print("  files:", ", ".join(n + (" (hidden)" if h else "") for n, h in r["files"]))
        if r["command"]:
            print(f"  type:  {r['command']}    ({r['why']})")
            print(f"  name for automatic start: {tagged(Path(path).name, r['command'])}")
        else:
            print(f"  {r['why']}")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    main(sys.argv[1:])
