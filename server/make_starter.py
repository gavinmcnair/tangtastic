#!/usr/bin/env python3
"""Makes the server starter: a server folder with the menu, the cores that may be
distributed, and EMPTY placeholder files where your own games and system ROMs go.

    python3 server/make_starter.py --folder DIR          make the folder
    python3 server/make_starter.py --tar FILE            make a .tar.gz of it

The skeleton is server/starter/ (README.txt, PLACEHOLDERS.txt and the empty
placeholders); the menu and cores come from release/tang-cores.tar.gz. No game and
no system ROM is included. An existing file in DIR is replaced only by a core or
the menu, never by a placeholder.
"""
import argparse, gzip, importlib.util, io, os, shutil, sys, tarfile, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HERE = os.path.dirname(os.path.abspath(__file__))


def load_make_folder():
    spec = importlib.util.spec_from_file_location('make_folder', os.path.join(HERE, 'make_folder.py'))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def build(folder):
    skeleton = os.path.join(HERE, 'starter')
    for top, _, files in os.walk(skeleton):
        for name in files:
            source = os.path.join(top, name)
            target = os.path.join(folder, os.path.relpath(source, skeleton))
            os.makedirs(os.path.dirname(target), exist_ok=True)
            if not os.path.exists(target):          # never over your own file
                shutil.copyfile(source, target)
    make_folder = load_make_folder()
    make_folder.from_release(folder)
    make_folder.finish(folder)


def tar(folder, path):
    """the same folder gives the same file: no dates, no owners"""
    names = []
    for top, dirs, files in os.walk(folder):
        dirs.sort()
        names += [os.path.relpath(os.path.join(top, f), folder) for f in files]
    with open(path, 'wb') as raw, gzip.GzipFile('', 'wb', 9, raw, mtime=0) as packed, \
            tarfile.open(fileobj=packed, mode='w', format=tarfile.USTAR_FORMAT) as t:
        for name in sorted(names):
            with open(os.path.join(folder, name), 'rb') as f:
                data = f.read()
            info = tarfile.TarInfo('tangtastic-server/' + name)
            info.size, info.mode = len(data), 0o644
            t.addfile(info, io.BytesIO(data))
    print('%s: %d files' % (path, len(names)))


def main():
    a = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    a.add_argument('--folder')
    a.add_argument('--tar')
    a = a.parse_args()
    if not a.folder and not a.tar:
        sys.exit('give --folder DIR or --tar FILE')
    if a.folder:
        build(a.folder)
        if a.tar:
            tar(a.folder, a.tar)
    else:
        with tempfile.TemporaryDirectory() as temp:
            build(temp)
            tar(temp, a.tar)


if __name__ == '__main__':
    main()
