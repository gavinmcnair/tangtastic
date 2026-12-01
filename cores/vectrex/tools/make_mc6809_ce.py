#!/usr/bin/env python3
"""Makes vendor/mc6809/mc6809i_ce.v from Greg Miller's mc6809i.v: the two clocks
E and Q (used as clock edges inside) become clock enables on one system clock,
so that no derived clock exists. Everything else is unchanged. Also writes
patches/mc6809i_ce.patch."""
import sys, difflib, os
here = os.path.dirname(os.path.abspath(__file__)) + '/..'
src = open(here + '/vendor/mc6809/mc6809i.v').read()
o = src
def rep(a, b):
    global src
    assert src.count(a) == 1, a
    src = src.replace(a, b)
rep("module mc6809i\n", "module mc6809i_ce\n")
rep("    input   E,\n    input   Q,\n",
    "    input   clk,       // system clock\n    input   e_fall,    // enable: the clock edge at which E falls\n    input   q_fall,    // enable: the clock edge at which Q falls\n")
rep("always @(negedge NMISample2 or posedge wNMIClear)\nbegin\n    if (wNMIClear == 1)\n        NMILatched <= 1;\n    else if (NMIMask == 0)\n        NMILatched <= 0;\n    else\n        NMILatched <= 1;\nend",
    "reg NMISample2_d = 1'b1;\nalways @(posedge clk)\nbegin\n    NMISample2_d <= NMISample2;\n    if (wNMIClear == 1)\n        NMILatched <= 1;\n    else if (NMISample2_d == 1 && NMISample2 == 0)\n        NMILatched <= (NMIMask == 0) ? 1'b0 : 1'b1;\nend")
rep("always @(negedge Q)\nbegin\n", "always @(posedge clk) if (q_fall)\nbegin\n")
rep("always @(negedge E)\nbegin\n", "always @(posedge clk) if (e_fall)\nbegin\n")

# power-up values: the signals are inactive (the original relies on unknown
# values at power on; a simulator that starts at 0 would take an NMI at once)
import re
for n in ("NMILatched NMISample NMISample2 IRQLatched IRQSample IRQSample2 FIRQLatched FIRQSample FIRQSample2 "
          "HALTLatched HALTSample HALTSample2 DMABREQLatched DMABREQSample DMABREQSample2 NMIMask").split():
    rep("reg     %s;\n" % n, "reg     %s = 1'b1;\n" % n)
open(here + '/vendor/mc6809/mc6809i_ce.v', 'w').write(src)
d = ''.join(difflib.unified_diff(o.splitlines(1), src.splitlines(1), 'mc6809i.v', 'mc6809i_ce.v'))
open(here + '/patches/mc6809i_ce.patch', 'w').write(d)
print(len(d.splitlines()), 'diff lines')
