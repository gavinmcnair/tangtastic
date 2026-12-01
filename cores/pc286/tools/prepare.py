#!/usr/bin/env python3
"""Put everything a build needs into one folder.

  prepare.py [--sim] [--noloadall] [--bios-define NAME] OUTDIR

OUTDIR gets: the upstream 286 sources with patches/286.patch applied, the SPK286 CPU,
our modules, NanoMig's companion modules, the assembled BIOS and the other ROM
contents, and sources.txt (the HDL files in compile order). With --sim the board-only
files are left out and the card driver's simulation switch is renamed (see
sim/README note in sim/build.sh).

Run from anywhere; paths are relative to this file.

Copyright (C) 2026. GPL-3.0-or-later.
"""
import argparse
import glob
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))     # pc286/
CORES = os.path.dirname(HERE)                                          # src/cores
UP = os.path.join(HERE, 'upstream')
COMMITS = {'286': '25b778e6ec4c', 'SPK286': 'f1e40898645e'}
NANOMIG = os.path.join(CORES, 'amiga500', 'upstream', 'src', 'misc')
SECTOR_RAM = os.path.join(CORES, 'atarist', 'upstream', 'src', 'tang', 'nano20k', 'gowin_dpb', 'sector_dpram.v')


def run(*cmd, **kw):
    r = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if r.returncode:
        sys.exit('failed: %s\n%s%s' % (' '.join(cmd), r.stdout, r.stderr))
    return r.stdout


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--sim', action='store_true')
    p.add_argument('--noloadall', action='store_true')
    p.add_argument('--bios-define', action='append', default=[])
    p.add_argument('out')
    a = p.parse_args()
    out = os.path.abspath(a.out)

    for name, want in COMMITS.items():
        got = run('git', '-C', os.path.join(UP, name), 'rev-parse', 'HEAD').strip()
        if not got.startswith(want):
            sys.exit('upstream/%s is at %s, expected %s' % (name, got[:12], want))
        if run('git', '-C', os.path.join(UP, name), 'status', '--porcelain').strip():
            sys.exit('upstream/%s has local changes: it must stay unchanged' % name)

    if os.path.exists(out):
        shutil.rmtree(out)
    os.makedirs(out)
    tree = out + '.tree'
    if os.path.exists(tree):
        shutil.rmtree(tree)
    shutil.copytree(os.path.join(UP, '286'), tree)
    run('git', '-C', tree, 'apply', '--whitespace=nowarn', os.path.join(HERE, 'patches', '286.patch'))

    files = []

    def take(path, name=None, listed=True):
        name = name or os.path.basename(path)
        dst = os.path.join(out, name)
        if os.path.exists(dst):
            sys.exit('two files named ' + name)
        shutil.copyfile(path, dst)
        if listed:
            files.append(name)

    spk = os.path.join(UP, 'SPK286')
    gen = os.path.join(spk, 'microcode', 'generated')
    for f in ('spk286_microcode_pkg.sv', 'spk286_microcode_rom.sv', 'spk286_microcode_sync_rom.sv'):
        take(os.path.join(gen, f))
    take(os.path.join(spk, 'rtl', 'spk286_protected_pkg.sv'))
    take(os.path.join(spk, 'rtl', 'spk286_tss_pkg.sv'))
    # the CPU without the hardware task switch (upstream's stand-ins answer with a fault)
    left_out = ['spk286_task_switch_service.sv', 'spk286_tss_service.sv',
                'spk286_tss_descriptor_service.sv', 'spk286_task_segment_service.sv']
    stand_in = ['spk286_task_switch_service.sv']
    if a.noloadall:
        left_out.append('spk286_loadall_service.sv')
        stand_in.append('spk286_loadall_service.sv')
    for f in sorted(glob.glob(os.path.join(spk, 'rtl', '*.sv'))):
        if f.endswith('_pkg.sv') or os.path.basename(f) in left_out:
            continue
        take(f)
    for f in stand_in:
        take(os.path.join(tree, 'rtl', 'cpu_trim', f))
    for f in sorted(glob.glob(os.path.join(tree, 'rtl', 'jtopl', '*.v'))):
        take(f)
    for f in ('pic8259', 'pit8254', 'kbd8042', 'adlib', 'sblaster', 'ega_planes', 'pc286_core', 'video',
              'sdram_bridge', 'pc286_system'):
        take(os.path.join(tree, 'rtl', f + '.sv'))
    for f in ('vdisk', 'gameport', 'hid_pc', 'sysctrl_pc', 'osd_pc', 'companion_pc', 'pc286_soc'):
        take(os.path.join(HERE, 'rtl', f + '.sv'))
    for f in ('mcu_spi.v', 'sd_card.v', 'sd_rw.v', 'sdcmd_ctrl.v'):
        take(os.path.join(NANOMIG, f))
    if not a.sim:
        take(SECTOR_RAM)
        for f in sorted(glob.glob(os.path.join(tree, 'rtl', 'board', 'hdmi', '*.sv'))):
            take(f)
        for f in ('sdram_nestang.v', 'gw2ar_sdram.sv', 'plls.v'):
            take(os.path.join(tree, 'rtl', 'board', f))
        take(os.path.join(HERE, 'rtl', 'pc286_top.sv'))
    else:
        # MiSTle's card modules split their pins when VERILATOR is defined; give that
        # switch another name so our own build decides
        for f in ('sd_card.v', 'sd_rw.v', 'sdcmd_ctrl.v'):
            path = os.path.join(out, f)
            text = open(path, encoding='latin-1').read().replace('`ifdef VERILATOR', '`ifdef SDSPLIT')
            text = text.replace('$display(', 'if (0) $display(')        # a line per sector otherwise
            open(path, 'w', encoding='latin-1').write(text)

    # ROM contents
    asm = [sys.executable, '-I', os.path.join(HERE, 'tools', 'asm286.py')]
    defines = ['-D' + d for d in a.bios_define]
    run(*asm, *defines, '-I', tree, os.path.join(tree, 'bios', 'bios.asm'),
        '-o', os.path.join(out, 'bios.bin'), '-l', os.path.join(out, 'bios.lst'), cwd=tree)
    b = open(os.path.join(out, 'bios.bin'), 'rb').read()
    if len(b) != 16384:
        sys.exit('the BIOS is %d bytes, not 16384' % len(b))
    with open(os.path.join(out, 'bios16.hex'), 'w') as f:
        f.writelines('%04x\n' % (b[i] | b[i + 1] << 8) for i in range(0, len(b), 2))
    run(sys.executable, '-I', os.path.join(tree, 'tools', 'mkhidtable.py'), os.path.join(out, 'hid_table.hex'))
    take(os.path.join(tree, 'fonts', 'vga8x16.hex'), listed=False)
    xml = open(os.path.join(HERE, 'config.xml'), 'rb').read()
    if not xml.startswith(b'<') or not 100 <= len(xml) < 2048:
        sys.exit('config.xml must start with < and be 100..2047 bytes, it is %d' % len(xml))
    with open(os.path.join(out, 'config.hex'), 'w') as f:
        f.writelines('%02x\n' % c for c in xml.ljust(2048, b'\0'))

    with open(os.path.join(out, 'sources.txt'), 'w') as f:
        f.writelines(n + '\n' for n in files)
    shutil.rmtree(tree)
    print('%s: %d source files, BIOS and ROM contents' % (out, len(files)))


if __name__ == '__main__':
    main()
