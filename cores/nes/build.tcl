# Gowin script for the NES core. Run through build.sh, which prepares work/ and
# checks the result.
set_device GW2AR-LV18QN88C8/I7 -device_version C

# board, companion and cartridge handling (this project)
add_file -type verilog "rtl/config.v"
add_file -type verilog "rtl/top.sv"
add_file -type verilog "rtl/nes_system.v"
add_file -type verilog "rtl/companion_nes.v"
add_file -type verilog "rtl/sysctrl_nes.v"
add_file -type verilog "rtl/hid_nes.v"
add_file -type verilog "rtl/osd_u8g2_xy.v"
add_file -type verilog "rtl/media.v"

# MiSTle's modules, unchanged
add_file -type verilog "work/third_party/mcu_spi.v"
add_file -type verilog "work/third_party/sd_card.v"
add_file -type verilog "work/third_party/sd_rw.v"
add_file -type verilog "work/third_party/sdcmd_ctrl.v"
add_file -type verilog "work/third_party/sector_dpram.v"

# NESTang (patched copies)
foreach f {nes.v cart.sv ppu.v apu.v compat.v dpram.v EEPROM_24C0x.sv
           game_loader.v autofire.v sdram_nes.v nes2hdmi.sv
           t65/T65_Pack.v t65/T65_ALU.v t65/T65_MCode.v t65/T65.v
           pllr/gowin_pll_nes.v pllr/gowin_pll_hdmi.v} {
    add_file -type verilog "work/src/$f"
}
foreach f [lsort [glob work/src/mappers/*.sv work/src/mappers/*.v]] {
    add_file -type verilog $f
}
foreach f [lsort [glob work/src/hdmi2/*.sv]] {
    add_file -type verilog $f
}

add_file -type cst "nes.cst"
add_file -type sdc "nes.sdc"

set_option -synthesis_tool gowinsynthesis
set_option -output_base_name nes
set_option -top_module top
set_option -verilog_std sysv2017
set_option -rw_check_on_ram 1
set_option -place_option 2
# the SD card and some flash pins are dual purpose; the JTAG pins are left alone
set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1

run all
