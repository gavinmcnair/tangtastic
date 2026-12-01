"""apply_delta.py ORIGIN_DIR DELTA_FILE : applies a delta made by mkdelta.py in place.
Block rule is that of shared/fetch.py apply_delta. A "# file PATH strip-cr" header means: first remove every CR from the
origin file (as tools/prepare.sh of the core does), then apply. A file missing in ORIGIN_DIR is created."""
import sys, os
root, d = sys.argv[1:3]
cur = None; blocks = {}; cr = {}
lines = open(d, 'rb').read().splitlines(True)
i = 0
while i < len(lines):
    if lines[i].startswith(b'# file '):
        parts = lines[i][7:].split()
        cur = parts[0].decode(); cr[cur] = b'strip-cr' in parts[1:]; blocks[cur] = []; i += 1; continue
    first, end, count = (int(x) for x in lines[i].split()[1:])
    blocks[cur].append((first, end, lines[i+1:i+1+count])); i += 1 + count
for f, bl in blocks.items():
    p = os.path.join(root, f)
    data = open(p, 'rb').read() if os.path.exists(p) else b''
    if cr[f]:
        data = data.replace(b'\r', b'')
    L = data.splitlines(True)
    for first, end, new in reversed(bl):
        L[first:end] = new
    os.makedirs(os.path.dirname(p) or '.', exist_ok=True)
    open(p, 'wb').writelines(L)
