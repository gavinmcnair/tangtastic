#!/usr/bin/env python3
"""apply_delta.py PATCH ORIGIN_TREE OUT_TREE
Reads an additions-only patch ("delta-v1") and writes ORIGIN_TREE with it applied into the
new folder OUT_TREE. Uses only the origin tree you give it and the lines in the patch."""
import os, shutil, sys
patch, src, dst = sys.argv[1:4]
if os.path.exists(dst):
    sys.exit('%s exists' % dst)
shutil.copytree(src, dst, ignore=shutil.ignore_patterns('.git'))
lines = open(patch, 'rb').read().splitlines(True)
i = 0
def put(rel, data):
    p = os.path.join(dst, rel); os.makedirs(os.path.dirname(p), exist_ok=True); open(p, 'wb').write(data)
while i < len(lines):
    l = lines[i]
    if l.startswith(b'#'): i += 1; continue
    w = l.split()
    if w[0:2] == [b'===', b'modify']:
        rel = w[2].decode(); i += 1
        old = open(os.path.join(src, rel), 'rb').read().splitlines(True)
        blocks = []
        while lines[i].strip() != b'=== end':
            first, end, cnt = (int(x) for x in lines[i].split()[1:4])
            blocks.append((first, end, lines[i + 1:i + 1 + cnt])); i += 1 + cnt
        i += 1
        for first, end, new in reversed(blocks):
            old[first:end] = new
        put(rel, b''.join(old))
    elif w[0:2] == [b'===', b'derive']:
        rel = w[2].decode(); frm = w[3].decode(); i += 1
        old = open(os.path.join(src, frm), 'rb').read().replace(b'\r\n', b'\n').splitlines(True)
        blocks = []
        while lines[i].strip() != b'=== end':
            first, end, cnt = (int(x) for x in lines[i].split()[1:4])
            blocks.append((first, end, lines[i + 1:i + 1 + cnt])); i += 1 + cnt
        i += 1
        for first, end, new in reversed(blocks):
            old[first:end] = new
        put(rel, b''.join(old))
    elif w[0:2] == [b'===', b'new']:
        rel = w[2].decode(); cnt = int(w[3]); put(rel, b''.join(lines[i + 1:i + 1 + cnt])); i += 1 + cnt
    elif w[0:2] == [b'===', b'delete']:
        os.remove(os.path.join(dst, w[2].decode())); i += 1
    else:
        sys.exit('unexpected line %d: %r' % (i, l))
