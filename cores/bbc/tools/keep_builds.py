#!/usr/bin/env python3
"""Copies every bitstream and flash image that a build could replace into
builds/<first 12 of SHA-256>_<where it was>, read only, and never removes or
changes anything there. build.sh runs this before it touches anything and
deploy.py before it writes. It fails (and so stops the build) if a copy cannot
be made and read back."""
import hashlib
import os
import pathlib
import shutil
import sys

root = pathlib.Path(__file__).resolve().parent.parent

PATTERNS = (
    "deploy/*/boot.core*",
    "deploy/*/flash_layout/*",
    "out/bbc.bin",
    "impl/pnr/bbc.bin",
)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def keep(path, base=root):
    """Keeps a copy of one file; returns the copy's path."""
    sha = digest(path)
    store = base / "builds"
    store.mkdir(exist_ok=True)
    name = path.relative_to(base).as_posix().replace("/", "_").replace(" ", "-")
    target = store / f"{sha[:12]}_{name}"
    if target.exists():
        if digest(target) != sha:
            sys.exit(f"{target} is damaged: it does not hold what its name says")
        return target
    part = target.with_name(target.name + ".part")
    part.unlink(missing_ok=True)
    shutil.copyfile(path, part)
    if digest(part) != sha:
        sys.exit(f"copy of {path} differs from the file")
    os.chmod(part, 0o444)
    os.replace(part, target)
    print(f"  kept {path.relative_to(base)} as {target.relative_to(base)}")
    return target


def keep_all(base=root):
    for pattern in PATTERNS:
        for path in sorted(base.glob(pattern)):
            if path.is_file():
                keep(path, base)


if __name__ == "__main__":
    keep_all()
