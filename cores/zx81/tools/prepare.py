#!/usr/bin/env python3
"""Makes gen/ from the upstream sources: the files that need a change.

  gen/t80/*.vhd   upstream T80, with the "entity" keyword and one operand
                  width that Gowin's VHDL front end insists on, and its
                  decoder kept out of block RAM
  gen/ym2149.sv   upstream sound chip, two array literals rewritten so that
                  Icarus Verilog accepts them too (same file for both)
  gen/zx8x.hex    the ROM image of rtl/zx8x.mif (8K ZX81, 4K ZX80)

Each change is also written to patches/ as a diff against upstream. Upstream
is never edited. Fails if the upstream text is not what is expected.
"""
import difflib
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent
up = root / "upstream" / "ZX81_MiSTer"
gen = root / "gen"
patches = root / "patches"


def write_patch(name, pairs):
    out = []
    for label, old, new in pairs:
        out += difflib.unified_diff(old.splitlines(True), new.splitlines(True),
                                    "a/" + label, "b/" + label)
    (patches / name).write_text("".join(out), newline="")


def t80():
    (gen / "t80").mkdir(parents=True, exist_ok=True)
    pairs, changed = [], 0
    for f in ("T80", "T80pa", "T80_ALU", "T80_MCode", "T80_Reg"):
        old = (up / "rtl/T80" / (f + ".vhd")).read_bytes().decode("latin-1")
        new, n = re.subn(r"(?m)^(\s*\w+\s*:\s*)work\.(T80)", r"\1entity work.\2", old)
        changed += n
        if f == "T80":
            # block I/O flags: Quartus accepts the unequal operands, VHDL does
            # not; the meaning is "the low three bits"
            new, m = re.subn(r'ioq and x"7"', 'ioq and "000000111"', new)
            if m != 1:
                sys.exit("T80.vhd: expected one 'ioq and x\"7\"', found %d" % m)
        if f in ("T80", "T80_MCode"):
            # Left to itself, Gowin puts part of the instruction decoder into a
            # block RAM clocked on every cycle; its slow output missed timing.
            # As logic it is faster and one block RAM is freed.
            new, m = re.subn(r"(?m)^(end %s;)" % f,
                             '\tattribute syn_romstyle : string;\r\n'
                             '\tattribute syn_romstyle of %s : entity is "logic";\r\n'
                             % f + r"\1", new)
            if m != 1:
                sys.exit(f + ".vhd: end of the entity not found")
        (gen / "t80" / (f + ".vhd")).write_bytes(new.encode("latin-1"))
        pairs.append(("rtl/T80/%s.vhd" % f, old, new))
    if changed != 4:
        sys.exit("T80: expected 4 instantiations to change, found %d" % changed)
    write_patch("t80-gowin.patch", pairs)


def ym2149():
    old = (up / "rtl/ym2149.sv").read_bytes().decode("latin-1").replace("\r\n", "\n")
    new, n1 = re.subn(r"ymreg\s*<= '\{default:0\};",
                      "for (int i = 0; i < 16; i = i + 1) ymreg[i] <= 8'd0;", old)
    m = re.search(r"wire \[7:0\] volTable\[64\] = '\{(.*?)\};", new, re.S)
    if n1 != 1 or not m:
        sys.exit("ym2149.sv is not the expected text")
    values = re.findall(r"8'h([0-9a-fA-F]{2})", m.group(1))
    if len(values) != 64:
        sys.exit("ym2149.sv: volume table has %d entries" % len(values))
    table = ["function [7:0] volTable(input [5:0] i);", "\tcase (i)"]
    table += ["\t\t6'd%d: volTable = 8'h%s;" % (i, v) for i, v in enumerate(values)]
    table += ["\tendcase", "endfunction"]
    new = new[:m.start()] + "\n".join(table) + new[m.end():]
    new, n2 = re.subn(r"volTable\[([ABC])\]", r"volTable(\1)", new)
    if n2 != 3:
        sys.exit("ym2149.sv: expected 3 uses of the volume table")
    # declarations before their first use
    for decl, before in (("reg [7:0] addr;\n", "assign ACTIVE"),
                         ("reg [7:0] ymreg[16];\n", "assign ACTIVE"),
                         ("reg [7:0] dout;\n", "assign DO = dout;")):
        if new.count(decl) != 1 or new.count(before) != 1:
            sys.exit("ym2149.sv: cannot move " + decl.strip())
        new = new.replace(decl, "")
        new = new.replace(before, decl + before)
    # Registers that upstream leaves to power up as zero would stay unknown in
    # a simulation. Those declared inside blocks move to the module, and a
    # block for simulation only zeroes them all; synthesis is not affected.
    local = ["reg [3:0]  cnt_div;", "reg        noise_div;", "reg [16:0] poly17;",
             "reg [4:0]  noise_gen_cnt;", "reg [11:0] tone_gen_cnt[1:3];",
             "reg [15:0] env_gen_cnt;", "reg env_hold;", "reg env_inc;"]
    for decl in local:
        new, k = re.subn(r"(?m)^[ \t]+" + re.escape(decl) + r"\n", "", new)
        if k != 1:
            sys.exit("ym2149.sv: declaration not found: " + decl)
    mark = "assign ACTIVE"
    new = new.replace(mark, "\n".join(local) + "\n" + mark)
    zeros = ["ena_div", "ena_div_noise", "cnt_div", "noise_div", "noise_gen_op",
             "poly17", "noise_gen_cnt", "tone_gen_op", "tone_gen_cnt[1]",
             "tone_gen_cnt[2]", "tone_gen_cnt[3]", "env_ena", "env_gen_cnt",
             "env_vol", "env_hold", "env_inc", "A", "B", "C"]
    block = ("`ifdef SIMULATION\ninitial begin\n" +
             "".join("\t%s = 0;\n" % z for z in zeros) + "end\n`endif\nendmodule")
    if new.count("endmodule") != 1:
        sys.exit("ym2149.sv: expected one module")
    new = new.replace("endmodule", block)
    (gen / "ym2149.sv").write_text(new)
    write_patch("ym2149-icarus.patch", [("rtl/ym2149.sv", old, new)])


def rom():
    text = (up / "rtl/zx8x.mif").read_text()
    data = {}
    body = text[text.index("BEGIN") + 5:text.rindex("END")]
    for line in body.split(";"):
        line = line.strip()
        if not line:
            continue
        addr, values = line.split(":")
        a = int(addr.strip().strip("[]").split("..")[0], 16)
        if ".." in addr:
            lo, hi = addr.strip().strip("[]").split("..")
            for x in range(int(lo, 16), int(hi, 16) + 1):
                data[x] = int(values.split()[0], 16)
            continue
        for i, v in enumerate(values.split()):
            data[a + i] = int(v, 16)
    if sorted(data) != list(range(12288)):
        sys.exit("zx8x.mif: expected exactly 12288 bytes, got %d" % len(data))
    (gen / "zx8x.hex").write_text("".join("%02x\n" % data[i] for i in range(12288)))
    (gen / "zx8x.bin").write_bytes(bytes(data[i] for i in range(12288)))


def machine_diff():
    """rtl/zx_machine.sv against the file it is derived from, for review."""
    old = (up / "ZX81.sv").read_bytes().decode("latin-1").replace("\r\n", "\n")
    new = (root / "rtl" / "zx_machine.sv").read_text()
    write_patch("zx_machine.diff", [("ZX81.sv", old, new)])


gen.mkdir(exist_ok=True)
patches.mkdir(exist_ok=True)
t80()
ym2149()
rom()
machine_diff()
print("gen/ prepared")
