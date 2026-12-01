# Gowin 1.9.11.03 script, run by build.sh from a build folder one level below
# build/ that holds src/ (made by tools/prepare.sh). Argument: 720 (default) or 480.
# (other arguments may follow: see tools/gowin_slot.sh)
set video 720
if {[lindex $argv 0] == "480"} { set video 480 }
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

foreach f [lsort [glob src/*.v src/*.sv]] {
    add_file $f
}
add_file ../../gb.cst
if {$video == 480} {
    add_file ../../gb480.sdc
} else {
    add_file ../../gb.sdc
}

set_option -synthesis_tool gowinsynthesis
set_option -output_base_name gb
set_option -verilog_std sysv2017
set_option -top_module gb_top
# the SD card pins are dual purpose; the JTAG pins are left alone
set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1
set_option -loading_rate 25.000
set_option -bit_compress 1
set_option -rw_check_on_ram 0
set_option -place_option 1
set_option -route_option 1

run all
