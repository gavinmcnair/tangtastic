#!/usr/bin/env python3
"""Turns the user's Mega Drive files into the plain dumps the core reads.

    tools/make_games.py OUTDIR FILE.zip|FILE.smd|FILE.md|DIR ...

For each cartridge found (in a zip too) it writes OUTDIR/<name>.md:
  .smd      512 byte header, then 16 KB blocks with odd bytes first and even
            bytes second: de-interleaved
  .md/.bin/.gen  copied unchanged (a .smd layout hiding under these names is
            recognised by its header and converted too)
The name is the zip's (or file's) name. Files that carry no "SEGA" header
after conversion are reported and still written. Reads only its inputs.
"""
import pathlib
import sys
import zipfile

ROM_SUFFIXES = (".smd", ".md", ".bin", ".gen")
LIMIT = 4 * 1024 * 1024


def has_header(data):
    return b"SEGA" in data[0x100:0x110]


def is_smd(data):
    return len(data) % 16384 == 512 and data[8:10] == b"\xaa\xbb" and not has_header(data)


def deinterleave(data):
    body = data[512:]
    out = bytearray(len(body))
    for at in range(0, len(body), 16384):
        block = body[at:at + 16384]
        out[at + 1:at + 16384:2] = block[:8192]
        out[at:at + 16384:2] = block[8192:]
    return bytes(out)


def cartridges(path):
    """(name without suffix, bytes) for each cartridge in a file"""
    if path.suffix.lower() == ".zip":
        with zipfile.ZipFile(path) as z:
            inside = [i for i in z.infolist()
                      if i.filename.lower().endswith(ROM_SUFFIXES) and i.file_size <= LIMIT + 512]
            for i in inside:
                name = path.stem if len(inside) == 1 else pathlib.PurePosixPath(i.filename).stem
                yield name, z.read(i)
    elif path.suffix.lower() in ROM_SUFFIXES:
        yield path.stem, path.read_bytes()


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    outdir = pathlib.Path(sys.argv[1])
    outdir.mkdir(parents=True, exist_ok=True)
    inputs = []
    for arg in sys.argv[2:]:
        p = pathlib.Path(arg)
        inputs += sorted(p.iterdir()) if p.is_dir() else [p]
    seen = {}
    count = 0
    for path in inputs:
        for name, data in cartridges(path):
            note = ""
            if is_smd(data):
                data = deinterleave(data)
                note = "de-interleaved"
            if not has_header(data):
                note += " NO SEGA HEADER"
            if len(data) > LIMIT:
                print("%s: %d bytes, over 4 MB, skipped" % (name, len(data)))
                continue
            if data in seen:
                note += " (same bytes as %s)" % seen[data]
            seen.setdefault(data, name)
            (outdir / (name + ".md")).write_bytes(data)
            count += 1
            print("%s.md: %d bytes %s" % (name, len(data), note.strip()))
    print("%d cartridges written to %s" % (count, outdir))


if __name__ == "__main__":
    main()
