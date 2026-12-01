#!/usr/bin/env python3
"""Icarus refuses a signal used before its declaration, which Gowin accepts.
sim_copy.py SOURCE.v COPY.v writes a copy of mcu_spi.v for simulation with the
declaration moved up (as loader/tools/sim_copy.py does). The synthesis build
uses the original file."""
import pathlib
import sys

src, dst = sys.argv[1], sys.argv[2]
name = pathlib.Path(src).name
text = open(src).read()


def replace(old, new):
    global text
    assert text.count(old) == 1, f"{name} changed: update tools/sim_copy.py"
    text = text.replace(old, new)


if name != "mcu_spi.v":
    sys.exit(f"nothing known about {name}")
early = "reg [3:0] spi_in_cnt;\n"
replace(early, "")
# the chip powers up with registers at zero; the simulator starts them unknown
replace("reg spi_data_in_ready;\n", "reg spi_data_in_ready = 1'b0;\n")
i = text.index(");\n") + 3          # just after the port list
open(dst, "w").write(text[:i] + early + text[i:])
