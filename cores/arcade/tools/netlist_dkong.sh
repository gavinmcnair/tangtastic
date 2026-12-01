#!/bin/sh
# Donkey Kong's two processors are VHDL: Gowin turns each, as built, into its
# simulation netlist, and tools/netlist_fast.py makes plain Verilog modules of
# them under the names dkong_top and i8035ip.v instantiate (T80pa, t48_core).
set -eu
cd "$(dirname "$0")/.."
. tools/files.sh
tools/prepare.sh > /dev/null
OUT=gen/netlist_dk
stamp() { cat $DK_T80 $DK_T48 sim/dkong/*.v tools/netlist_fast.py tools/netlist_dkong.sh | shasum -a 256; }
if [ -f $OUT/T80pa.v ] && [ -f $OUT/t48_core.v ] && [ -f $OUT/stamp ] &&
   [ "$(stamp)" = "$(cat $OUT/stamp)" ]; then
    exit 0
fi
mkdir -p $OUT
make_one() {   # name of the netlist, name of the module, wrapper, VHDL files
    name=$1; module=$2; wrap=$3; shift 3
    dir=build/netlist_dk_$name
    mkdir -p $dir
    {
        echo "set_device GW2A-LV18PG256C8/I7 -name GW2A-18C"
        for f in "$@"; do echo "add_file ../../$f"; done
        echo "add_file ../../sim/dkong/$wrap.v"
        echo "set_option -synthesis_tool gowinsynthesis"
        echo "set_option -output_base_name $name"
        echo "set_option -vhdl_std vhd2008"
        echo "set_option -verilog_std sysv2017"
        echo "set_option -top_module $wrap"
        echo "set_option -use_sspi_as_gpio 1"
        echo "set_option -use_mspi_as_gpio 1"
        echo "set_option -gen_verilog_sim_netlist 1"
        echo "run all"
    } > $dir/netlist.tcl
    : > $dir/netlist.log
    rm -f $dir/impl/pnr/$name.vo
    (cd $dir && nice -n 15 ../../tools/gowin_slot.sh \
        ../../../../shared/tang/tools/gw_sh.sh netlist.tcl -NSAppSleepDisabled YES \
        < /dev/null > netlist.log 2>&1) || true
    vo=$dir/impl/pnr/$name.vo
    [ -s $vo ] && grep -q '^endmodule' $vo ||
        { echo "no netlist: see $dir/netlist.log" >&2; exit 1; }
    cp $vo $OUT/$name.vo
    NETLIST_OWN_MODELS="SDPB SP" python3 tools/netlist_fast.py $OUT/$name.vo \
        $OUT/$module.v $module $OUT/${module}_prims.v
}
make_one t80 T80pa t80_wrap $DK_T80
make_one t48 t48_core t48_wrap $DK_T48
stamp > $OUT/stamp
