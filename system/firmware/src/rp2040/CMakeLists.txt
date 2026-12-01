#
# CMakeLists.txt - FPGA Companion for rp2040
#
#
# to build for waveshare rp2040-zero do
#  cmake -DBOARD=WS2040ZERO ..
# to build for Pico2 or Pico2-W do
#  cmake -DBOARD=PICO2 ..
#
# You might need to delete CMakeCache.txt when changing the BOARD

cmake_minimum_required(VERSION 3.13)

set(PROJECT fpga_companion)

# Opt-in alternative JTAG transport: drives the Tang Nano 20K's FPGA via
# its onboard BL616 USB-JTAG bridge (connect the Tang Nano's own USB-C
# port to the companion's USB host port) instead of bit-banged GPIO
# wiring. Off by default until validated against real hardware; enable
# with -DUSB_JTAG=ON. Only meaningful for MSP20K.
option(USB_JTAG "Use the Tang Nano 20K's onboard USB-JTAG bridge instead of GPIO wiring" OFF)

# Debug-only: hardcode a WiFi network to connect to when config.ini
# isn't present on the USB stick (which gets unplugged a lot during
# JTAG-log debugging sessions). Off by default - never enable this
# for a real build, since the values below end up compiled into the
# firmware. Set with e.g. -DDEBUG_WIFI_FALLBACK=ON -DDEBUG_WIFI_SSID=xxx -DDEBUG_WIFI_PASS=yyy
option(DEBUG_WIFI_FALLBACK "Hardcode a fallback WiFi network for debugging (never enable for a real build)" OFF)
set(DEBUG_WIFI_SSID "" CACHE STRING "SSID for DEBUG_WIFI_FALLBACK")
set(DEBUG_WIFI_PASS "" CACHE STRING "Password for DEBUG_WIFI_FALLBACK")
set(DEBUG_WIFI_SSID2 "" CACHE STRING "Second network for DEBUG_WIFI_FALLBACK, optional")
set(DEBUG_WIFI_PASS2 "" CACHE STRING "Password for the second network")
# preferred over the four settings above: a header defining the same four
# macros, which copes with any character in a key (written by system/build.sh)
set(DEBUG_WIFI_HEADER "" CACHE STRING "Header with the DEBUG_WIFI_FALLBACK networks")
set(HTTP_CORE_HOST "" CACHE STRING "host:port of the core web server, overrides the default in menu.c")
if(HTTP_CORE_HOST)
   add_compile_definitions(HTTP_CORE_SERVER="http://${HTTP_CORE_HOST}/")
endif()

# Debug-only: two unauthenticated plaintext TCP servers (jtag log
# viewer on port 6666, raw JTAG bit-bang console on port 6667) useful
# while debugging JTAG issues without a UART adapter. Off by default -
# anyone on the same network could otherwise read internal logs or
# directly manipulate the FPGA's JTAG pins.
option(FAST_AUTO "Switch on DMA and runs of sectors by themselves after a start" OFF)
option(SDC_WRITES_HELD "Rescue build: no card writes until allowed" OFF)

option(CORE_CHANGE_RESTARTS "Restart the system on every change of core, as before" OFF)

option(MENU_FLASH_WRITE "Allow the menu self-update to write the Tang's flash" ON)

option(DEBUG_JTAG_NETWORK_TOOLS "Expose jtag-log/raw-jtag debug servers over the network (insecure, debug-only)" OFF)
# FTP (any password is accepted) and a telnet shell on the local network
option(NETWORK_SERVICES "FTP and telnet servers on the local network (no protection)" ON)
if(NOT NETWORK_SERVICES)
   add_compile_definitions(NO_NETWORK_SERVICES)
endif()

message(" __  __ _ ____ _____ _")
message(" |  \\/  (_) ___|_   _| | ___")
message(" | |\\/| | \\___ \\ | | | |/ o_)")
message(" |_|  |_|_|____/ |_| |_|\\___|")
message(" http://github.com/MiSTle-Dev")

message("==============================")
message("      Board is ${BOARD}")
message("==============================")

# workaround for VS Code extension for Raspberry Pi Pico development
set(PICO_BOARD pico_w CACHE STRING "Board type")

# The BOARD option selects which board to build for
# Regular Pico (W) by default
set(BOARD PICO CACHE STRING "Board type. Can be PICO, PICO2, WS2040ZERO, SH20KLITE, DEV20K, MSP20K, DEV25K")

set(BOARDS PICO PICO2 WS2040ZERO SH20KLITE DEV20K MSP20K DEV25K)
if( NOT BOARD IN_LIST BOARDS)
    message(FATAL_ERROR "BOARD must be one of ${BOARDS}")
endif()

# This will also work for the the Pico-W and the regular Pico. The
# firmware detects it and acts accordingly
set(PICO2BOARDS PICO2 DEV25K MSP20K)
if( BOARD IN_LIST PICO2BOARDS)
   message("Building for RP2350")
   set(PICO_BOARD pico2_w)
   set(TARGET rp2350)
else()
   message("Building for RP2040")
   set(PICO_BOARD pico_w)
   set(TARGET rp2040)
endif()

# the HTTPS client's mbedTLS (the SDK's copy): this file decides what is in it.
# Read by the SDK's pico_mbedtls, so set before pico_sdk_init
set(PICO_MBEDTLS_CONFIG_FILE "http_tls_config.h")

# Pull in SDK (must be before project)
include(./pico_sdk_import.cmake)

project(${PROJECT} C CXX ASM)
set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)

if (PICO_SDK_VERSION_STRING VERSION_LESS "2.2.0")
    message(FATAL_ERROR "Raspberry Pi Pico SDK version 2.2.0 (or later) required. Your version is ${PICO_SDK_VERSION_STRING}")
endif()

pico_sdk_init()

# Pull in FreeRTOS
include(./FreeRTOS_Kernel_import.cmake)

# u8g2
file(GLOB U8G2_SRC ../u8g2/csrc/*.c)
add_library(u8g2 ${U8G2_SRC})

add_executable(${PROJECT}
	../main.c
	mcu_hw.c
	bluetooth.c
	../sysctrl.c
	../hidparser.c
	../hid.c
	../sdc.c
	../osd_u8g2.c
	../menu.c
	../loader_service.c
	../card_copy.c
	../core_switch.c
	../session.c
	../inifile.c
	../at_wifi.c
	../puff.c
	../fatfs/source/ff.c
	../fatfs/source/ffunicode.c
	../u8g2/sys/bitmap/common/u8x8_d_bitmap.c
	../tusb_xinput/xinput_host.c
	../tusb_asix/asix_host.c
	../config.c
	../freertos_callbacks.c
	../xml.c
	../ps2helper.c
	../ftpd.c
	../telnetd.c
)

family_add_pico_pio_usb(${PROJECT})

target_compile_definitions(${PROJECT} PRIVATE
        PICO_FLASH_ASSUME_CORE1_SAFE=1
        # sector data goes to the FPGA as one SPI transfer (mcu_hw_spi_write)
        MCU_HW_SPI_BLOCK=1
        # words, 6 KB: the radio's task also does Bluetooth LE's pairing sums
        CYW43_TASK_STACK_SIZE=1536
        MCU_HW_SPI_FAST=1
        PIO_USB_DP_PIN_DEFAULT=2
        PICO_DEFAULT_PIO_USB_DP_PIN=2
	# CFG_TUSB_DEBUG=2
)

if(${BOARD} STREQUAL PICO)
   add_compile_definitions(${PROJECT} PRIVATE MISTLE_BOARD=0 ENABLE_WIFI ENABLE_BLUETOOTH)
   add_custom_command(TARGET ${PROJECT} POST_BUILD COMMAND ${CMAKE_COMMAND} -E cmake_echo_color --cyan "Firmware has been built for Raspberry Pi Pico or Pico-W.")
elseif(${BOARD} STREQUAL PICO2)
   add_compile_definitions(${PROJECT} PRIVATE MISTLE_BOARD=1 ENABLE_WIFI ENABLE_BLUETOOTH)
   add_custom_command(TARGET ${PROJECT} POST_BUILD COMMAND ${CMAKE_COMMAND} -E cmake_echo_color --cyan "Firmware has been built for Raspberry Pi Pico2 or Pico2-W.")
elseif(${BOARD} STREQUAL WS2040ZERO)
   add_compile_definitions(${PROJECT} PRIVATE MISTLE_BOARD=2)
   target_sources(${PROJECT} PRIVATE ../jtag.c ../gowin.c usb_jtag.c)
   target_sources(${PROJECT} PRIVATE usb_descriptors.c)
   target_link_libraries(${PROJECT} PRIVATE tinyusb_device)
   add_custom_command(TARGET ${PROJECT} POST_BUILD COMMAND ${CMAKE_COMMAND} -E cmake_echo_color --cyan "Firmware has been built for Waveshare RP2040-Zero.")
elseif(${BOARD} STREQUAL SH20KLITE)
   add_compile_definitions(${PROJECT} PRIVATE MISTLE_BOARD=3)
   add_compile_definitions(${PROJECT} PICO_XOSC_STARTUP_DELAY_MULTIPLIER=64)
   add_custom_command(TARGET ${PROJECT} POST_BUILD COMMAND ${CMAKE_COMMAND} -E cmake_echo_color --cyan "Firmware has been built for MiSTeryShield20k-Lite.")
elseif(${BOARD} STREQUAL DEV20K)
   add_compile_definitions(${PROJECT} PRIVATE MISTLE_BOARD=4)
   add_compile_definitions(${PROJECT} PICO_XOSC_STARTUP_DELAY_MULTIPLIER=64)
   add_custom_command(TARGET ${PROJECT} POST_BUILD COMMAND ${CMAKE_COMMAND} -E cmake_echo_color --cyan "Firmware has been built for MiSTeryDev20k.")
   target_sources(${PROJECT} PRIVATE sdio.c ../jtag.c ../gowin.c usb_jtag.c)
   target_sources(${PROJECT} PRIVATE usb_descriptors.c)
   target_link_libraries(${PROJECT} PRIVATE tinyusb_device)
elseif(${BOARD} STREQUAL MSP20K)
   add_compile_definitions(${PROJECT} PRIVATE MISTLE_BOARD=5 ENABLE_WIFI ENABLE_BLUETOOTH)
   add_custom_command(TARGET ${PROJECT} POST_BUILD COMMAND ${CMAKE_COMMAND} -E cmake_echo_color --cyan "Firmware has been built for MiSTeryShieldPicoTN20k.")
   target_sources(${PROJECT} PRIVATE ../jtag.c ../gowin.c)
   target_sources(${PROJECT} PRIVATE pio_jtag.c)
   # streams a core file from a webserver on the local network into
   # the JTAG upload pipeline, as an alternative to a USB stick/SD
   # card - see gowin_upload_core_http()
   target_sources(${PROJECT} PRIVATE http_client.c ../download.c)
   # http and https. HTTP_CLIENT_TLS: lwipopts.h hands SNTP's time to the client
   add_compile_definitions(HTTP_CLIENT_TLS)
   target_link_libraries(${PROJECT} PRIVATE pico_mbedtls)
   # compressed copies unpacked as they arrive (../unpack.h): zlib's unpacking
   set(ZLIB_DIR ${CMAKE_CURRENT_LIST_DIR}/../../../vendor/zlib)
   set(ZLIB_SRC ${ZLIB_DIR}/inflate.c ${ZLIB_DIR}/inftrees.c ${ZLIB_DIR}/inffast.c
                ${ZLIB_DIR}/adler32.c ${ZLIB_DIR}/crc32.c ${ZLIB_DIR}/zutil.c)
   target_sources(${PROJECT} PRIVATE ../unpack.c ${ZLIB_SRC})
   set_source_files_properties(${ZLIB_SRC} PROPERTIES COMPILE_OPTIONS "-O3;-w")
   target_include_directories(${PROJECT} PRIVATE ${ZLIB_DIR})
   target_compile_definitions(${PROJECT} PRIVATE Z_SOLO)
   pico_generate_pio_header(${PROJECT} ${CMAKE_CURRENT_LIST_DIR}/jtag.pio)
   if(USB_JTAG)
      add_compile_definitions(${PROJECT} PRIVATE USE_USB_JTAG)
      # changing the core without restarting the system;
      # CORE_CHANGE_RESTARTS keeps the restart on every change
      add_compile_definitions(ENABLE_CORE_SWITCH)
      # runs of sectors through the menu core, written while a download arrives
      add_compile_definitions(MCU_HW_SPI_BULK)
      # ON: the faster ways switch themselves on half a minute after a start
      if(SDC_WRITES_HELD)
         add_compile_definitions(SDC_WRITES_HELD)
      endif()
      if(FAST_AUTO)
         add_compile_definitions(FAST_AUTO)
      endif()
      target_sources(${PROJECT} PRIVATE ../sdc_bulk.c)
      # menu music: the menu core plays it from the card; this software fetches
      # the files and tells the core where they lie
      add_compile_definitions(MENU_MUSIC)
      target_sources(${PROJECT} PRIVATE ../music_table.c ../music_sync.c ../music_pace.c)
      # OFF: the menu in the Tang's flash is never written, whatever is released
      if(NOT MENU_FLASH_WRITE)
         add_compile_definitions(MENU_NO_FLASH_WRITE)
      endif()
      if(CORE_CHANGE_RESTARTS)
         add_compile_definitions(CORE_CHANGE_RESTARTS)
      endif()
      # cores staged from the SD card into this chip's flash
      target_sources(${PROJECT} PRIVATE ../core_store.c ../wifi_setup.c ../server_setup.c)
      # the menu kept in the Tang's flash
      target_sources(${PROJECT} PRIVATE ../menu_flash.c ../jtag_spi.c ../menu_update.c)
      if(SOFTWARE_BUILD)
         add_compile_definitions(SOFTWARE_BUILD=${SOFTWARE_BUILD})
      endif()
      target_link_libraries(${PROJECT} PRIVATE pico_flash)
      target_sources(${PROJECT} PRIVATE ../tusb_ftdi/ftdi_host.c)
      target_include_directories(${PROJECT} PRIVATE ${CMAKE_CURRENT_LIST_DIR}/../tusb_ftdi)
      add_custom_command(TARGET ${PROJECT} POST_BUILD COMMAND ${CMAKE_COMMAND} -E cmake_echo_color --yellow "USB_JTAG enabled: Tang Nano 20K FPGA driven via its onboard USB-JTAG bridge.")
      # usb_jtag.c/usb_descriptors.c expose the companion's own GPIO
      # JTAG pins as a PC-driven FTDI-MPSSE debug interface over the
      # companion's native USB port - mcu_hw_jtag_tms/data/set_pins
      # now mean "talk to the Tang Nano's bridge" instead, and the
      # external GPIO pins they'd bit-bang are being repurposed, so
      # this unrelated, pre-existing feature can't coexist with
      # USB_JTAG: it would silently get rerouted to the Tang Nano
      # instead of controlling the companion's own GPIO pins, and could
      # issue TMS shifts wider than this transport's valid 1-7 bit range.
   else()
      target_sources(${PROJECT} PRIVATE usb_jtag.c)
      target_sources(${PROJECT} PRIVATE usb_descriptors.c)
      target_link_libraries(${PROJECT} PRIVATE tinyusb_device)
   endif()
   if(DEBUG_WIFI_FALLBACK)
      if(DEBUG_WIFI_HEADER)
         add_compile_definitions(DEBUG_WIFI_FALLBACK DEBUG_WIFI_HEADER="${DEBUG_WIFI_HEADER}")
      else()
         add_compile_definitions(${PROJECT} PRIVATE
            DEBUG_WIFI_FALLBACK
            DEBUG_WIFI_FALLBACK_SSID="${DEBUG_WIFI_SSID}"
            DEBUG_WIFI_FALLBACK_PASS="${DEBUG_WIFI_PASS}"
            DEBUG_WIFI_FALLBACK_SSID2="${DEBUG_WIFI_SSID2}"
            DEBUG_WIFI_FALLBACK_PASS2="${DEBUG_WIFI_PASS2}"
         )
      endif()
      add_custom_command(TARGET ${PROJECT} POST_BUILD COMMAND ${CMAKE_COMMAND} -E cmake_echo_color --red "DEBUG_WIFI_FALLBACK enabled: a hardcoded WiFi network is compiled into this build. Do not distribute it.")
   endif()
   if(DEBUG_JTAG_NETWORK_TOOLS)
      add_compile_definitions(${PROJECT} PRIVATE DEBUG_JTAG_NETWORK_TOOLS)
      add_custom_command(TARGET ${PROJECT} POST_BUILD COMMAND ${CMAKE_COMMAND} -E cmake_echo_color --red "DEBUG_JTAG_NETWORK_TOOLS enabled: unauthenticated jtag-log/raw-jtag servers are exposed on the network.")
   endif()
elseif(${BOARD} STREQUAL DEV25K)
   add_compile_definitions(${PROJECT} PRIVATE MISTLE_BOARD=6)
   add_custom_command(TARGET ${PROJECT} POST_BUILD COMMAND ${CMAKE_COMMAND} -E cmake_echo_color --cyan "Firmware has been built for GW3A/GW5A Dev25k.")
   target_sources(${PROJECT} PRIVATE sdio.c ../jtag.c ../gowin.c usb_jtag.c)
   target_sources(${PROJECT} PRIVATE usb_descriptors.c)
   target_sources(${PROJECT} PRIVATE pio_jtag.c)
   target_link_libraries(${PROJECT} PRIVATE tinyusb_device)
   pico_generate_pio_header(${PROJECT} ${CMAKE_CURRENT_LIST_DIR}/jtag.pio)
else()
   message(FATAL_ERROR "BOARD must be PICO, PICO2, WS2040ZERO, SH20KLITE, DEV20K, MSP20K or DEV25K")
endif()

target_include_directories(${PROJECT} PRIVATE
      ${CMAKE_CURRENT_LIST_DIR}
      ${CMAKE_CURRENT_LIST_DIR}/../fatfs/source
      ${CMAKE_CURRENT_LIST_DIR}/../u8g2/csrc
      ${CMAKE_CURRENT_LIST_DIR}/../tusb_xinput
      ${CMAKE_CURRENT_LIST_DIR}/../tusb_asix
)

string(APPEND CMAKE_C_FLAGS " -Os -fdata-sections -ffunction-sections -Wno-error=incompatible-pointer-types" )

target_link_libraries(${PROJECT} PRIVATE pico_stdlib pico_multicore)
target_link_libraries(${PROJECT} PRIVATE FreeRTOS-Kernel FreeRTOS-Kernel-Heap4)
target_link_libraries(${PROJECT} PRIVATE hardware_pio hardware_dma hardware_spi hardware_adc)
target_link_libraries(${PROJECT} PRIVATE pico_cyw43_arch_lwip_sys_freertos)
target_link_libraries(${PROJECT} PRIVATE pico_btstack_cyw43 pico_btstack_classic pico_btstack_ble)
target_link_libraries(${PROJECT} PRIVATE tinyusb_host tinyusb_board u8g2)
target_link_libraries(${PROJECT} PRIVATE pico_lwip_sntp)

pico_add_extra_outputs(${PROJECT})
pico_enable_stdio_usb(${PROJECT} 0)
pico_enable_stdio_uart(${PROJECT} 1)

add_custom_target(flash
    COMMAND echo "Flashing ${PROJECT} ..."
    COMMAND openocd -f interface/cmsis-dap.cfg -f target/${TARGET}.cfg -c "adapter speed 5000" -c "program ${PROJECT}.elf verify reset exit"
    DEPENDS "${PROJECT}"
    COMMENT "Flash target using openocd"
)

target_link_options(${PROJECT} PRIVATE -Xlinker --print-memory-usage)
target_compile_options(${PROJECT} PRIVATE -Wall -Wextra)
	
add_custom_target(reset
    COMMAND echo "Reseting ${PROJECT} for ${TARGET} ..."
    COMMAND openocd -f interface/cmsis-dap.cfg -f target/${TARGET}.cfg -c init -c reset -c exit
    COMMENT "Reset target using openocd"
)

if(${BOARD} STREQUAL WS2040ZERO)
  add_custom_target(term COMMAND term.sh /dev/ttyACM0 460800)
else()
  add_custom_target(term COMMAND term.sh /dev/ttyACM0 921600)
endif()
