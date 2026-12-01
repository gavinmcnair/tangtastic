#!/usr/bin/env python3
"""Collects built cores into release/tang-cores.tar.gz.

    python3 shared/make_release.py [--from TREE]

Build the cores first (docs/building.md). Only cores that may be distributed in
built form go in, with their licence texts; no games and no system ROMs.
TREE: where the builds are, if not this repository.
"""
import argparse, gzip, hashlib, io, os, subprocess, sys, tarfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# system folder: (core, built file, [licence texts from the build tree])
SYSTEMS = {
    'Game Boy': ('gb', 'out/gameboy.bin', ['licences']),
    'Mega Drive': ('genesis', 'out/md.bin',
                   ['upstream/genthang/LICENSE', 'upstream/genthang/THIRD_PARTY.md',
                    'upstream/mega20k/LICENSE', 'upstream/mega20k/THIRD-PARTY.txt']),
    'NES': ('nes', 'out/nes.bin', ['upstream/COPYING']),
    'PC 286': ('pc286', 'out/pc286.bin',
               ['upstream/286/LICENSE', 'upstream/SPK286/LICENSE',
                'upstream/286/rtl/board/Apache-2.0.txt',
                'upstream/286/rtl/board/MIT-hdl-util-hdmi.txt',
                'upstream/286/fonts/README.md']),
    'Sinclair QL': ('ql', 'out/ql.bin', ['upstream/NanoQL/LICENSE']),
    'Uzebox': ('uzebox', 'out/uzebox.bin', []),
}
MENU = [('loader.bin', 'out/loader.bin'), ('loader.sum', 'out/loader.sum'),
        ('loader.fs', 'impl/pnr/loader.fs')]


def read(path):
    with open(path, 'rb') as f:
        return f.read()


def collect(tree):
    files = {}
    cores = os.path.join(tree, 'cores')
    for name, built in MENU:
        files[name] = read(os.path.join(cores, 'loader', built))
    files['LICENCES.txt'] = (
        'The menu (loader.bin, loader.fs): pass it on under GPL-3.0, with its source.\n'
        'See cores/loader/README.md in the repository. Each system folder holds the\n'
        'terms of its core. The source of everything here is the repository these\n'
        'files came with, plus the projects it names at the commits it names.\n\n'
        'Every core here also contains SPI and SD card modules of the MiSTle project\n'
        '(mcu_spi.v, sd_card.v) for which that project states no licence. See\n'
        'docs/licences.md before passing these files on.\n').encode()
    files['GPL-3.0.txt'] = read(os.path.join(ROOT, 'cores', 'ql', 'LICENSE'))
    for system, (core, built, licences) in SYSTEMS.items():
        base = os.path.join(cores, core)
        files['%s/boot.core' % system] = read(os.path.join(base, built))
        files['%s/LICENCES.txt' % system] = read(os.path.join(ROOT, 'cores', core, 'LICENCES.md'))
        files['%s/licences/GPL-3.0.txt' % system] = files['GPL-3.0.txt']
        for item in licences:
            path = os.path.join(base, item)
            if os.path.isdir(path):
                for n in sorted(os.listdir(path)):
                    files['%s/licences/%s' % (system, n)] = read(os.path.join(path, n))
            else:
                label = item.replace('upstream/', '').replace('/', '-')
                files['%s/licences/%s' % (system, label)] = read(path)
    return files


def main():
    a = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    a.add_argument('--from', dest='tree', default=ROOT)
    tree = a.parse_args().tree
    files = collect(tree)
    sums = ''.join('%s  %s\n' % (hashlib.sha256(files[n]).hexdigest(), n) for n in sorted(files))
    files['SHA256SUMS'] = sums.encode()
    out = os.path.join(ROOT, 'release')
    os.makedirs(out, exist_ok=True)
    archive = os.path.join(out, 'tang-cores.tar.gz')
    # the same files give the same archive: no dates or owners of this computer
    with open(archive, 'wb') as raw, gzip.GzipFile('', 'wb', 9, raw, mtime=0) as packed, \
            tarfile.open(fileobj=packed, mode='w', format=tarfile.USTAR_FORMAT) as t:
        for name in sorted(files):
            info = tarfile.TarInfo('tang-cores/' + name)
            info.size, info.mode = len(files[name]), 0o644
            t.addfile(info, io.BytesIO(files[name]))
    lines = []
    for name in sorted(os.listdir(out)):
        if name != 'SHA256SUMS' and os.path.isfile(os.path.join(out, name)):
            lines.append('%s  %s\n' % (hashlib.sha256(read(os.path.join(out, name))).hexdigest(), name))
    with open(os.path.join(out, 'SHA256SUMS'), 'w') as f:
        f.writelines(lines)
    print('release/tang-cores.tar.gz: %d files, %d bytes' % (len(files), os.path.getsize(archive)))


if __name__ == '__main__':
    main()
