#!/usr/bin/env python3
"""Fetches what a core needs from the projects it comes from.

    python3 shared/fetch.py                 the shared SD card files (all cores)
    python3 shared/fetch.py spectrum msx    those, and the named cores' sources

Run "git submodule update --init --depth 1" first. Nothing of other projects that has no
licence, or only allows non-commercial use, is kept in this repository: it is
taken from where its authors publish it, at a fixed commit, and checked.
Cores with a fetch script of their own (see their README) are not listed here.
"""
import hashlib
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GH = 'https://github.com/'
CLONES = {   # core: [(folder, repository, commit)]
    'spectrum': [('upstream', 'MiSTle-Dev/zx-spectrum', '37cc8a05821f22ff2ceefa5fc8b1279890b83998')],
    'msx': [('upstream', 'RetroSilicon/MSXnano', '38eb7cdce4a27387c4eb1190798a28662579380d')],
    'cpc': [('upstream', 'jb6128/TangCPCnano', '6743f2c9a78443f7300a3a5b3c4dc81acf12a048')],
    'ql': [('upstream/NanoQL', 'pR-0000/NanoQL', '3f8e88c87844917becff63d834f2118bdc19dad6'),
           ('upstream/Minerva', 'MarcelKilgus/Minerva', '29e5365f6c0333d47410160a75f66fda3532ff1c')],
    'pdp11': [('upstream/PDP2011Nano', 'MiSTle-Dev/PDP2011Nano',
               '25e71c679bdac8b7254f37ce2d1ce0985586d82a')],
    'nanodeco': [('upstream', 'danboid/nanodeco', '7610d3471939fc5fb78e21a01dbd6e9b787941b9')],
    'pacman': [('upstream', 'harbaum/Pacman-TangNano9k', '9498dfd1f8b4bade66577b1bd8259398859cf976')],
}
BY_HASH = {  # core: repositories searched for the files in sources.sha256
    'arcade': [('MiSTer-devel/Arcade-Scramble_MiSTer', '52b7b50711cbdef12cbbd7b37326bb61dff1928e'),
               ('MiSTer-devel/Arcade-Galaxian_MiSTer', 'e6b4dc5e7a89b2f9aceeed338eab71ea9b5624aa'),
               ('MiSTer-devel/Arcade-DonkeyKong_MiSTer', '737a576b0b5510a71f0aea68a3d5b5560ed5d468'),
               ('Schmiddty/SMSTangNano20k', '5684d309f91f5a518b2cd6becfa6e327d35c135a')],
}


def sha(path):
    with open(path, 'rb') as f:
        return hashlib.sha256(f.read()).hexdigest()


def clone(folder, repository, commit):
    if not os.path.isdir(os.path.join(folder, '.git')):
        os.makedirs(folder, exist_ok=True)
        subprocess.run(['git', 'init', '-q', folder], check=True)
        subprocess.run(['git', '-C', folder, 'fetch', '-q', '--depth', '1',
                        GH + repository + '.git', commit], check=True)
        subprocess.run(['git', '-C', folder, '-c', 'core.autocrlf=false', 'checkout', '-q',
                        'FETCH_HEAD'], check=True)
    head = subprocess.check_output(['git', '-C', folder, 'rev-parse', 'HEAD'], text=True).strip()
    if head != commit:
        sys.exit('%s is at %s, not %s' % (folder, head[:12], commit[:12]))
    print('  %s at %s' % (repository, commit[:12]))


def apply_delta(path, delta):
    """our changes to a file: blocks "@ first end count" followed by the lines
    that take the place of lines first..end-1"""
    with open(path, 'rb') as f:
        lines = f.read().splitlines(True)
    with open(delta, 'rb') as f:
        change = f.read().splitlines(True)
    blocks, i = [], 0
    while i < len(change):
        first, end, count = (int(n) for n in change[i].split()[1:])
        blocks.append((first, end, change[i + 1:i + 1 + count]))
        i += 1 + count
    for first, end, new in reversed(blocks):
        lines[first:end] = new
    with open(path, 'wb') as f:
        f.writelines(lines)


def shared_files():
    cores = os.path.join(ROOT, 'cores')
    count = 0
    for core in sorted(os.listdir(cores)):
        manifest = os.path.join(cores, core, 'mistle.sha256')
        if not os.path.isfile(manifest):
            continue
        for line in open(manifest):
            wanted, to, origin = line.split()
            target = os.path.join(cores, core, to)
            source = os.path.join(ROOT, origin)
            if not os.path.isfile(source):
                sys.exit('missing %s: run "git submodule update --init --depth 1"' % origin)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(source, target)
            change = os.path.join(cores, core, os.path.basename(to) + '.delta')
            if os.path.isfile(change):
                apply_delta(target, change)
            if sha(target) != wanted:
                sys.exit('%s: not the expected file (is the submodule at its commit?)' % target)
            count += 1
    print('shared SD card files in place: %d' % count)


def by_hash(core):
    folder = os.path.join(ROOT, 'cores', core)
    have = {}
    for repository, commit in BY_HASH[core]:
        into = os.path.join(folder, 'upstream', repository.split('/')[1])
        clone(into, repository, commit)
        for top, folders, files in os.walk(into):
            if '.git' in folders:
                folders.remove('.git')
            for name in files:
                path = os.path.join(top, name)
                if not os.path.islink(path):
                    have.setdefault(sha(path), path)
    missing = []
    for line in open(os.path.join(folder, 'sources.sha256')):
        wanted, to = line.rstrip('\n').split('  ', 1)
        if wanted in have:
            target = os.path.join(folder, to)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(have[wanted], target)
        else:
            missing.append(to)
    if missing:
        sys.exit('not found in those repositories:\n  ' + '\n  '.join(missing))
    print('  %s: sources in place' % core)


def main():
    for core in sys.argv[1:]:
        if core not in CLONES and core not in BY_HASH and core != 'pce':
            sys.exit('%s: nothing listed here; see cores/%s/README.md' % (core, core))
    shared_files()
    for core in sys.argv[1:]:
        for folder, repository, commit in CLONES.get(core, []):
            clone(os.path.join(ROOT, 'cores', core, folder), repository, commit)
        if core in BY_HASH:
            by_hash(core)
        if core == 'pce':
            subprocess.run(['sh', os.path.join(ROOT, 'cores', 'pce', 'tools',
                                               'fetch_upstream.sh')], check=True)


if __name__ == '__main__':
    main()
