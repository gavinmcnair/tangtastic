# Turns the upstream T80 (VHDL) into Gowin's Verilog simulation netlist, so
# that Verilator can run the very processor that is built. Run from build/t80
# (tools/netlist.sh; after zx81/tools/t80_netlist.tcl):
#   gw_sh ../../tools/t80_netlist.tcl
set root ../..
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C
add_file $root/upstream/src/T80/T80_Pack.vhd
add_file $root/upstream/src/T80/T80_ALU.vhd
add_file $root/upstream/src/T80/T80_MCode.vhd
add_file $root/upstream/src/T80/T80_Reg.vhd
add_file $root/upstream/src/T80/T80.vhd
add_file $root/upstream/src/T80/T80pa.vhd
add_file $root/sim/t80_wrap.v
set_option -synthesis_tool gowinsynthesis
set_option -output_base_name t80
set_option -vhdl_std vhd2008
set_option -verilog_std sysv2017
set_option -top_module t80_wrap
set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1
set_option -gen_verilog_sim_netlist 1
run all
