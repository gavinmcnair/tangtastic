#!/usr/bin/env python3
"""Make the 286 PC's disk images from freely licensed packages.

  mkdisks.py OUTDIR [--hd-mb N] [--add HOSTDIR] [--run "DIR\\PROGRAM [ARGS]"]

Writes  OUTDIR/FreeDOS boot.img      a 1.44 MB floppy that boots FreeDOS to A:\\>
        OUTDIR/FreeDOS hard disk.hdd a hard disk (default 20 MB, one FAT16 partition)
                                     that boots FreeDOS to C:\\>, with room for programs

Sources (downloads/, fetched by tools/fetch.sh, checked there by SHA-256):
  FreeDOS 1.3 Floppy Edition   kernel, command interpreter and tools (GPL and others)
  FDXMS286 0.03                the XMS driver for a 286 (GPL-2.0)
and from upstream/286 (GPL-3.0-or-later): bios/mbr.asm, bios/bootfat16.asm,
dos/mouse.asm (assembled with tools/asm286.py) and the FAT code of tools/fatimg.py.

--add copies what is in HOSTDIR into C:\\GAMES on the hard disk (names that do not fit
DOS' 8.3 are left out and listed). --run makes the hard disk start a program from
C:\\GAMES when it boots: --run "MONKEY\\MONKEY" changes to C:\\GAMES\\MONKEY and
starts MONKEY; when it ends, the DOS prompt is there.

Without --add the images are the same, byte for byte, every time.

Copyright (C) 2026. GPL-3.0-or-later. Layout and DOS configuration follow tools/mkhd.py
of 286-on-tang-nano20k.
"""
import importlib.util
import io
import os
import struct
import subprocess
import sys
import tempfile
import zipfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UP = os.path.join(HERE, 'upstream', '286')
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('fatimg', os.path.join(UP, 'tools', 'fatimg.py'))
fatimg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fatimg)

FD = os.path.join(HERE, 'downloads', 'fd13', 'FD13-FloppyEdition.zip')
XMS = os.path.join(HERE, 'downloads', 'fdxms286', 'fdxms286.zip')

TOOLS = ['COMMAND.COM', 'ATTRIB.COM', 'DELTREE.COM', 'FC.EXE', 'FDAPM.COM', 'FDISK.EXE', 'FDISK.INI',
         'FORMAT.EXE', 'MEM.EXE', 'MORE.EXE', 'SYS.COM', 'XCOPY.EXE']


def config(drive):
    return ('LASTDRIVE=Z\r\nBUFFERS=20\r\nFILES=40\r\n'
            'DEVICE=%s:\\FREEDOS\\BIN\\FDXMS286.SYS\r\nDOS=HIGH\r\n'
            'SHELL=%s:\\FREEDOS\\BIN\\COMMAND.COM %s:\\FREEDOS\\BIN /E:1024 /P=%s:\\FDAUTO.BAT\r\n'
            % (drive, drive, drive, drive)).encode()


def autoexec(drive):
    return ('@echo off\r\n'
            'set DOSDIR=%s:\\FREEDOS\r\n'
            'path %s:\\FREEDOS\\BIN\r\n'
            'prompt $p$g\r\n'
            'set BLASTER=A220 I7 D1 T3\r\n'
            'mouse\r\n'
            'ver\r\n'
            'echo 286 PC ready.\r\n' % (drive, drive)).encode()


def assemble(source, tmp):
    out = os.path.join(tmp, os.path.basename(source) + '.bin')
    r = subprocess.run([sys.executable, '-I', os.path.join(HERE, 'tools', 'asm286.py'), '-I', UP, source, '-o', out],
                       capture_output=True, text=True)
    if r.returncode:
        sys.exit(r.stderr)
    return open(out, 'rb').read()


def contents(tmp):
    """the files that go on both disks: name -> data"""
    with zipfile.ZipFile(FD) as z:
        floppy = z.read('144m/x86BOOT.img')
    path = os.path.join(tmp, 'source.img')
    open(path, 'wb').write(floppy)
    src = fatimg.Fat(path)
    files = {'KERNEL.SYS': src.read('KERNEL.SYS')}
    for n in TOOLS:
        files['FREEDOS/BIN/' + n] = src.read('FREEDOS/BIN/' + n)
    src.d.close()
    src.f.close()
    with zipfile.ZipFile(XMS) as z:
        files['FREEDOS/BIN/FDXMS286.SYS'] = z.read('BIN/FDXMS286.SYS')
        files['FREEDOS/DOC/FDXMS286.TXT'] = z.read('DOC/FDXMS286/FDXMS286.TXT')
        files['FREEDOS/DOC/GPL2.TXT'] = z.read('DOC/FDXMS286/LICENSE.TXT')
    files['FREEDOS/BIN/MOUSE.COM'] = assemble(os.path.join(UP, 'dos', 'mouse.asm'), tmp)
    return files, floppy


def fill(path, files, drive):
    fs = fatimg.Fat(path)
    fs.write('KERNEL.SYS', files['KERNEL.SYS'], 0x27)        # first, as SYS would
    fs.mkdir('FREEDOS')
    fs.mkdir('FREEDOS/BIN')
    fs.mkdir('FREEDOS/DOC')
    for name, data in files.items():
        if name != 'KERNEL.SYS':
            fs.write(name, data)
    fs.write('FDCONFIG.SYS', config(drive))
    fs.write('FDAUTO.BAT', autoexec(drive))
    if drive == 'C':
        fs.mkdir('GAMES')
    fs.save()
    fs.d.close()
    fs.f.close()


def make_floppy(out, files, source):
    img = bytearray(source)
    bps, spc, rsvd, nfat, nroot, tot, media, spf = struct.unpack_from('<HBHBHHBH', img, 11)
    data = (rsvd + nfat * spf) * bps + nroot * 32
    img[rsvd * bps:] = bytes(len(img) - rsvd * bps)           # empty FATs, root and data
    for k in range(nfat):
        img[(rsvd + k * spf) * bps:(rsvd + k * spf) * bps + 3] = bytes([media, 0xFF, 0xFF])
    assert data < len(img)
    open(out, 'wb').write(img)
    fill(out, files, 'A')


def make_hard_disk(out, files, mb, tmp, add=None, program=None):
    heads, spt, start = 16, 63, 63
    cyls = min(mb * 2048 // (heads * spt), 1024)
    total = cyls * heads * spt
    part = total - start
    spc = 4 if part <= 262144 else 8 if part <= 524288 else 16
    rsvd, nfat, nroot = 1, 2, 512
    rootsec = nroot * 32 // 512
    spf = 1
    while True:
        clusters = (part - rsvd - nfat * spf - rootsec) // spc
        need = ((clusters + 2) * 2 + 511) // 512
        if need <= spf:
            break
        spf = need
    if not 4085 <= clusters < 65525:
        sys.exit('this size does not make a FAT16 disk')

    def chs(lba):
        c, r = divmod(lba, heads * spt)
        h, s = divmod(r, spt)
        c = min(c, 1023)
        return bytes([h, (s + 1) | (c >> 8) << 6, c & 0xFF])

    img = bytearray(total * 512)
    mbr = assemble(os.path.join(UP, 'bios', 'mbr.asm'), tmp)
    assert len(mbr) <= 0x1BE
    img[:len(mbr)] = mbr
    ptype = 0x06 if part >= 65536 else 0x04
    img[0x1BE:0x1CE] = bytes([0x80]) + chs(start) + bytes([ptype]) + chs(total - 1) + struct.pack('<II', start, part)
    img[510:512] = b'\x55\xAA'
    code = assemble(os.path.join(UP, 'bios', 'bootfat16.asm'), tmp)
    assert len(code) <= 0x1FE - 0x3E
    boot = bytearray(512)
    boot[:3] = b'\xEB\x3C\x90'
    boot[3:11] = b'PC286   '
    struct.pack_into('<HBHBHHBHHHII', boot, 11, 512, spc, rsvd, nfat, nroot, part if part < 65536 else 0, 0xF8, spf,
                     spt, heads, start, part if part >= 65536 else 0)
    boot[36:62] = struct.pack('<BBBI11s8s', 0x80, 0, 0x29, 0x28610001, b'PC286 HD   ', b'FAT16   ')
    boot[0x3E:0x3E + len(code)] = code
    boot[510:512] = b'\x55\xAA'
    base = start * 512
    img[base:base + 512] = boot
    for k in range(nfat):
        a = base + (rsvd + k * spf) * 512
        img[a:a + 4] = b'\xF8\xFF\xFF\xFF'
    open(out, 'wb').write(img)
    fill('%s@%d' % (out, start), files, 'C')
    if add or program:
        fs = fatimg.Fat('%s@%d' % (out, start))
        if add:
            fs.copy_host(add, 'GAMES/')
        if program:
            words = program.split()
            folder, _, name = words[0].replace('/', '\\').rpartition('\\')
            more = 'cd \\GAMES\\%s\r\n%s\r\ncd \\\r\n' % (folder, ' '.join([name] + words[1:]))
            fs.write('FDAUTO.BAT', autoexec('C') + more.encode('ascii'))
        fs.save()
        fs.d.close()
        fs.f.close()
    return clusters, spc


def main(argv):
    if not argv or argv[0].startswith('-'):
        sys.exit(__doc__)
    out, mb, add, program = argv[0], 20, None, None
    rest = argv[1:]
    while rest:
        if rest[0] == '--hd-mb' and len(rest) > 1:
            mb = int(rest[1])
        elif rest[0] == '--add' and len(rest) > 1:
            add = rest[1]
        elif rest[0] == '--run' and len(rest) > 1:
            program = rest[1]
        else:
            sys.exit(__doc__)
        rest = rest[2:]
    os.makedirs(out, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        files, source = contents(tmp)
        fl = os.path.join(out, 'FreeDOS boot.img')
        hd = os.path.join(out, 'FreeDOS hard disk.hdd')
        make_floppy(fl, files, source)
        clusters, spc = make_hard_disk(hd, files, mb, tmp, add, program)
    print('%s: %d bytes' % (fl, os.path.getsize(fl)))
    print('%s: %d bytes, FAT16, %d clusters of %d KB' % (hd, os.path.getsize(hd), clusters, spc // 2))


if __name__ == '__main__':
    main(sys.argv[1:])
