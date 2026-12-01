# The source files, shared by build.sh and sim/system.sh. Paths from ql/.
U=upstream/NanoQL/src
# the core (also simulated)
CORE="rtl/ql_core.sv rtl/ql_ipc_builtin.sv rtl/ql_rom_source.sv rtl/ql_sysctrl.sv
 rtl/ql_zx8302.sv rtl/ql_boot_status.sv rtl/ql_hdmi_window.sv rtl/ql_video_test.sv
 rtl/ql_sd_request_arbiter.sv rtl/ql_companion_osd.sv rtl/ql_companion_hid.sv
 rtl/ql_sd_rom_loader.sv rtl/ql_ipc_rom_loader.sv
 rtl/ql_zx8301.sv $U/ql_video_scanout.sv $U/ql_video_snapshot.sv $U/ql_sdram_memory.sv
 $U/ql_sdram_router.sv $U/ql_cpu_bus_bridge.sv $U/ql_timing.sv $U/ql_memory_map.sv
 $U/ql_sd_boot_rom.sv $U/ql_cpu_address.sv $U/ql_cpu_phase.sv $U/ql_sd_qlromext.sv
 $U/ql_microdrive_stream.sv $U/ql_cpu_fx68k.sv $U/companion/ql_rom_sector_buffer.sv
 $U/companion/vendor/ql_sd_card.sv $U/sdram/sdram.v $U/ql_test_pattern.sv $U/fx68k/fx68k.sv
 $U/fx68k/fx68kAlu.sv $U/fx68k/uaddrPla.sv vendor/mistle/mcu_spi.v
 vendor/mistle/sector_dpram.v"
SD="vendor/mistle/sd_card.v vendor/mistle/sd_rw.v vendor/mistle/sdcmd_ctrl.v"
