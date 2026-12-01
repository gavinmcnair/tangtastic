# Gowin build of the 286 PC. build.sh prepares build/src (patched upstream sources, our
# modules, NanoMig's companion modules and the ROM contents, all in one folder: Gowin
# looks for $readmemh files beside the source file) and runs this in build/gowin.
set src [file normalize [file dirname [info script]]/build/src]
set board [file normalize [file dirname [info script]]/board]

set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

# the files in their order: sources.txt, written by tools/prepare.py
set fh [open "$src/sources.txt" r]
foreach f [split [read $fh] "\n"] { if {$f ne ""} { add_file "$src/$f" } }
close $fh
add_file "$board/pc286.cst"
add_file "$board/pc286.sdc"

set_option -synthesis_tool gowinsynthesis
set_option -output_base_name pc286
set_option -top_module pc286_top
set_option -verilog_std sysv2017
set_option -print_all_synthesis_warning 1
# the card pins and the companion's are dual-purpose pins
set_option -use_sspi_as_gpio 1
# never use_jtag_as_gpio: no further core could be loaded
set_option -use_jtag_as_gpio 0
set_option -place_option 1
run all
