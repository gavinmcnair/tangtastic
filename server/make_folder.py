#!/usr/bin/env python3
"""Fills a server folder with the menu and the cores.

    python3 server/make_folder.py                 the cores in release/
    python3 server/make_folder.py --upstream      also fetch other projects'
                                                  released cores from GitHub
    python3 server/make_folder.py --folder DIR    default: sdcard/

It writes only <System>/boot.core, licence texts, the empty starting entries,
the menu and catalog.txt. Your own files under <System>/disk/ and
<System>/flash_layout/ are never changed or removed. No game or system ROM is
fetched.
"""
import argparse, hashlib, os, subprocess, sys, tarfile, urllib.parse, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GH = 'https://github.com/MiSTle-Dev/'
# system: (project, release, file, SHA-256 of the download)
UPSTREAM = {
    'Amiga 500': ('NanoMig', 'v0.16-beta', 'NanoMig_500_v0.16-beta.bin',
                  '5d4545b7711a85e3e0df94caae32ec59425e32e6132b4d5700a3dceec607d5aa'),
    'Apple II': ('NanoApple2', '1.5', 'nanoapple2_tn20k.bin',
                 '0cbe2e735fa3ce8aef13462224700973146b7576956894a0c4d1b097f032ee1c'),
    'Atari 2600': ('A2600Nano', 'v2.5', 'a2600nano_tn20k.bin',
                   'e73e467858bb4da491163df89aa52beec0c5b6a8bbb3f1656edb625e3d8d36e5'),
    'Atari ST': ('MiSTeryNano', 'v1.2.10', 'atarist.bin',
                 '2e066676093078fa5ad857bfa2b485c0b22fdb3ddda4a7154b4d292cd9af509f'),
    'Commodore 16': ('C16Nano', 'v9', 'C16Nano_TN20k.bin',
                     'c4cec095efec0adcec838fc2bf392faa146f75986b9530c79b279afb63bb54f0'),
    'Commodore 64': ('C64Nano', 'v2.9.13', 'c64nano.bin',
                     'a11db9a9212ec2ae4c21183b820837dab83b1a6cd11dddeee2b543aaf41c9b33'),
    'Mac': ('NanoMac', 'v1.3', 'nanomac.fs',
            '9ac23b9fc07bbd5cbb498d509606962114b877bf4cf83f799cff1a8ed66695e6'),
    'SNES': ('snescore', 'v0.1', 'snestang_mistle_nano20k.fs',
             'f1d57ae3b3fbc7b766ad7ed87e3d34acf4b2af80db478d54db9016a2c2c9b165'),
    'VIC-20': ('VIC20Nano', 'v2.5.0', 'vic20nano_tn20k.bin',
               '85336aeb5f2b2cb675d73368414178489d8d2e2307f846c7a3d78ddb34f41085'),
    'ZX Spectrum': ('zx-spectrum', 'v1.1.1', 'zxspectrum_nano20k.fs',
                    '4eb62aeb0e5807375c25b7c30223e96cae6bce741767cd53704ec969908fa8db'),
}
# an entry that starts the machine with empty drives
DESKTOPS = {'Atari ST': '!GEM Desktop', 'Commodore 16': '!BASIC', 'Commodore 64': '!BASIC',
            'VIC-20': '!BASIC', 'ZX Spectrum': '!ZX Spectrum BASIC',
            'PC 286': 'PC with empty drives'}


def put(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    try:
        with open(path, 'rb') as f:
            if f.read() == data:
                return False
    except FileNotFoundError:
        pass
    with open(path + '.part', 'wb') as f:
        f.write(data)
    os.replace(path + '.part', path)
    return True


def from_release(folder):
    archive = os.path.join(ROOT, 'release', 'tang-cores.tar.gz')
    changed = 0
    with tarfile.open(archive) as t:
        for member in t.getmembers():
            parts = member.name.split('/')
            if not member.isfile() or parts[0] != 'tang-cores' or '..' in parts:
                continue
            rel = parts[1:]
            if rel in (['SHA256SUMS'], ['loader.fs']):
                continue
            changed += put(os.path.join(folder, *rel), t.extractfile(member).read())
    print('from release/: %d files new or changed' % changed)


def convert(fs):
    """Gowin's text bitstream (.fs) as the bytes the box loads"""
    import tempfile
    with tempfile.TemporaryDirectory() as temp:
        source, target = os.path.join(temp, 'in.fs'), os.path.join(temp, 'out.bin')
        with open(source, 'wb') as f:
            f.write(fs)
        subprocess.run([sys.executable, '-I',
                        os.path.join(ROOT, 'shared', 'tang', 'tools', 'fs_to_bin.py'),
                        source, target], check=True, stdout=subprocess.DEVNULL)
        with open(target, 'rb') as f:
            return f.read()


def download(url):
    """the whole file; a connection that ends early is resumed where it stopped"""
    data, size = b'', None
    for attempt in range(40):
        request = urllib.request.Request(url, headers={'Range': 'bytes=%d-' % len(data)} if data else {})
        try:
            with urllib.request.urlopen(request, timeout=300) as reply:
                if size is None:
                    size = int(reply.headers.get('Content-Length', 0)) or None
                if data and reply.status != 206:
                    data = b''                     # the server ignored the range
                while len(data) < (64 << 20):
                    part = reply.read(1 << 20)
                    if not part:
                        break
                    data += part
        except OSError as e:
            print('  %s' % e)
        if size is None or len(data) >= size:
            return data
        print('  connection ended at %d of %d bytes, resuming' % (len(data), size))
    return data


def from_upstream(folder):
    for system, (project, release, name, wanted) in UPSTREAM.items():
        url = '%s%s/releases/download/%s/%s' % (GH, project, release, name)
        print('%s: %s %s ...' % (system, project, release), flush=True)
        data = download(url)
        if hashlib.sha256(data).hexdigest() != wanted:
            sys.exit('%s is not the expected file: nothing written for %s' % (url, system))
        if name.endswith('.fs'):
            data = convert(data)
        put(os.path.join(folder, system, 'boot.core'), data)
        put(os.path.join(folder, system, 'SOURCE.txt'),
            ('boot.core is the release %s of\n%s%s\nTerms and source: see that project.\n'
             % (release, GH, project)).encode())


def finish(folder):
    catalog = ['# Label|file: the cores offered by the system menu', 'Main Menu|loader.bin']
    for system in sorted(os.listdir(folder)):
        if system.startswith(('_', '.')) or not os.path.isfile(
                os.path.join(folder, system, 'boot.core')):
            continue
        disk = os.path.join(folder, system, 'disk')
        os.makedirs(disk, exist_ok=True)
        if system in DESKTOPS and not any(n.endswith('.core') for n in os.listdir(disk)):
            put(os.path.join(disk, DESKTOPS[system] + '.core'),
                b'starts the machine with empty drives\n')
        catalog.append('%s|%s/boot.core' % (system, urllib.parse.quote(system)))
    put(os.path.join(folder, 'catalog.txt'), ('\n'.join(catalog) + '\n').encode())
    print('%s: %d systems' % (folder, len(catalog) - 2))


def main():
    a = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    a.add_argument('--folder', default=os.path.join(ROOT, 'sdcard'))
    a.add_argument('--upstream', action='store_true')
    a = a.parse_args()
    os.makedirs(a.folder, exist_ok=True)
    from_release(a.folder)
    if a.upstream:
        from_upstream(a.folder)
    finish(a.folder)


if __name__ == '__main__':
    main()
