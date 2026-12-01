# Run through build.sh (it prepares the sources, takes a build slot and checks
# the result). Sources are those of gen/src (tools/prepare.sh).
set_device GW2AR-LV18QN88C8/I7 -name GW2AR-18C

# HDMI first: these files declare their ports without a net type, so they must
# come before any file that leaves `default_nettype none set.
foreach f {
    hdmi.sv serializer.sv tmds_channel.sv packet_assembler.sv packet_picker.sv
    audio_clock_regeneration_packet.sv audio_info_frame.sv audio_sample_packet.sv
    auxiliary_video_information_info_frame.sv
    source_product_description_info_frame.sv
} { add_file gen/src/$f }

# The order matters: several files set `default_nettype none and do not set it
# back, and Gowin carries that into the files added after them.
foreach f {
    mcu_spi.v sd_card.v sd_rw.v sdcmd_ctrl.v sector_dpram.v
    companion_rom_loader.v cart_loader.v hid_pce.v sysctrl_pce.v companion_pce.v
    pce_tn20k_top.v joypad.v
    osd_u8g2.v pce_reset_seq.v rom_loader.v flash_reader.v
    pce_scandoubler.v crt_lite_px.v pce_colour_pal.v pce_hdmi_di.v
    pce_sdram_bank2.v pce_sdram_bank2_client.v clocks_slow.v
    init_pkg.vhd dpram.vhd vram_bram.vhd wram_bram.vhd dprom.vhd
    pce_top_extram.vhd huc6270.vhd psg.vhd cd_stub_mist.vhd
    huc6260.vhd huc6202.vhd CEGen.vhd
    HUC6280.vhd HUC6280_PKG.vhd HUC6280_CPU.vhd HUC6280_ALU.vhd HUC6280_AG.vhd
    AddSubBCD.vhd HUC6280_MC.vhd
} { add_file gen/src/$f }
add_file pce.cst
add_file pce.sdc

set_option -synthesis_tool gowinsynthesis
set_option -output_base_name pce
set_option -verilog_std sysv2017
set_option -top_module pce_tn20k_top
# the SD card pins are dual purpose; the JTAG pins are left alone, so that the
# Pico can load the next core. No flash pins are used.
set_option -use_sspi_as_gpio 1
set_option -rw_check_on_ram 1
set_option -timing_driven 1
set_option -place_option 2
set_option -route_option 2
set_option -bit_compress 0

run all
