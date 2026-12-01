#!/usr/bin/env python3
"""The 65C02 sound processor's microcode, in fewer block RAMs.

upstream/gen/65c02.uc is 4096 words of 42 bits, which Gowin puts into 11 block
RAMs. The columns fall into groups that only ever take 16 combinations or
fewer, so each group can be stored as a 4 bit code and turned back into its
columns by one LUT4 per column: 19 stored bits, 5 block RAMs, same timing in
clocks, same value for every address (checked here, and by sim/ucode.sh).

Writes gen/65c02_pack.uc and gen/65c02.vh (upstream's 65c02.vh with the memory
replaced)."""
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent.parent
upstream = root / "upstream/gen"
words = [l.split("//")[0].strip().replace("_", "")
         for l in (upstream / "65c02.uc").read_text().split("\n")]
words = [w for w in words if w]
assert len(words) == 4096 and all(len(w) == 42 and set(w) <= {"0", "1"} for w in words)
W = 42


def bit(word, b):
    return word[W - 1 - b]


def combos(cols):
    return sorted({tuple(bit(w, c) for c in cols) for w in set(words)})


def group_columns(seed):
    """Greedy: grow a group while it still has 16 combinations or fewer."""
    state = seed

    def rnd(n):
        nonlocal state
        state = (state * 1103515245 + 12345) & 0x7FFFFFFF
        return (state >> 8) % n

    rest = list(range(W))
    for i in range(W - 1, 0, -1):
        j = rnd(i + 1)
        rest[i], rest[j] = rest[j], rest[i]
    groups = []
    while rest:
        g = [rest.pop(0)]
        while True:
            cands = [(len(combos(g + [c])), rnd(1000), c) for c in rest]
            cands = [x for x in cands if x[0] <= 16]
            if not cands:
                break
            c = min(cands)[2]
            g.append(c)
            rest.remove(c)
        groups.append(g)
    return groups


def width(g):
    return min(len(g), max(1, (len(combos(g)) - 1).bit_length()))


best = None
for seed in (48,):       # the best of seeds 1..400
    gs = group_columns(seed)
    bits = sum(width(g) for g in gs)
    if best is None or bits < best[0]:
        best = (bits, gs, seed)
bits, groups, seed = best

lines, decode, off = [], [], 0
tables = []
for g in groups:
    k = width(g)
    if k == len(g):                      # stored as they are
        tables.append((off, k, None))
        for i, c in enumerate(g):
            decode.append(f"assign ucode_data[{c:2d}] = ucode_q[{off + i}];")
    else:
        cs = combos(g)
        code = {v: i for i, v in enumerate(cs)}
        tables.append((off, k, code))
        for i, c in enumerate(g):
            table = sum(int(cs[n][i]) << n for n in range(len(cs)))
            decode.append(f"wire [15:0] uct{c} = 16'h{table:04x};")
            decode.append(f"assign ucode_data[{c:2d}] = uct{c}[ucode_q[{off + k - 1}:{off}]];"
                          if k == 4 else
                          f"assign ucode_data[{c:2d}] = uct{c}[{{{4 - k}'d0, ucode_q[{off + k - 1}:{off}]}}];")
    off += k
assert off == bits

for w in words:
    v = 0
    for g, (o, k, code) in zip(groups, tables):
        key = tuple(bit(w, c) for c in g)
        field = sum(int(key[i]) << i for i in range(k)) if code is None else code[key]
        v |= field << o
    lines.append(format(v, f"0{bits}b"))
    # the proof: decoding gives back the original word
    back = [None] * W
    for g, (o, k, code) in zip(groups, tables):
        field = (v >> o) & ((1 << k) - 1)
        if code is None:
            for i, c in enumerate(g):
                back[c] = str((field >> i) & 1)
        else:
            vals = combos(g)[field]
            for i, c in enumerate(g):
                back[c] = vals[i]
    assert "".join(back[W - 1 - j] for j in range(W)) == w

vh = (upstream / "65c02.vh").read_text()
a = vh.index("reg  [41:0] ucode_rom")
end = "assign ucode_data = ucode_rom[uaddr];"
b = vh.index(end) + len(end)
block = f"""// Packed by tools/pack_ucode.py: {bits} stored bits for 42, groups of
// columns with 16 combinations or fewer decoded by one LUT per column.
reg  [{bits - 1}:0] ucode_rom[0:2**12-1];
wire [{bits - 1}:0] ucode_q;
wire [41:0] ucode_data;

initial begin
    $readmemb("65c02_pack.uc",ucode_rom);
end

assign ucode_q = ucode_rom[uaddr];
""" + "\n".join(decode)
(root / "gen").mkdir(exist_ok=True)
(root / "gen/65c02_pack.uc").write_text("\n".join(lines) + "\n")
(root / "gen/65c02.vh").write_text(vh[:a] + block + vh[b:])
# the 8051's index ROMs as 9 bit binary: Gowin does not take 12 bit hex
# entries into a 9 bit memory without complaint (patches/nd_rom9.v.patch)
for n in "01":
    v = [int(x, 16) for x in (upstream / f"pidx9_{n}.hex").read_text().split()]
    assert len(v) == 2048 and max(v) < 512
    (root / f"gen/pidx9_{n}.uc").write_text("".join(f"{x:09b}\n" for x in v))
print(f"65C02 microcode: 42 -> {bits} bits, groups {[len(g) for g in groups]}, "
      f"4096 words checked (seed {seed})")
