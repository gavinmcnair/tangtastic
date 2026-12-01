#ifndef _TUSB_FTDI_HOST_H_
#define _TUSB_FTDI_HOST_H_

#ifdef __cplusplus
extern "C" {
#endif

#include "host/usbh.h"
#include "host/usbh_pvt.h"

// Host-mode TinyUSB driver for the Tang Nano 20K's onboard BL616 JTAG
// bridge, which enumerates as an FTDI FT2232H-compatible device
// (VID:PID 0403:6010) and speaks the standard FTDI MPSSE command
// protocol over its bulk endpoints. Used as an alternative JTAG
// transport to the external GPIO wiring (see mcu_hw_jtag_* in
// mcu_hw.c): connect the Tang Nano's own USB-C port to the
// companion's USB host port instead of wiring TMS/TCK/TDI/TDO by
// hand. Confirmed working against real hardware (IDCODE read and a
// full SRAM bitstream write) via a Python/pyftdi + instrumented
// openFPGALoader prototype before this was written.

// Must be >= the largest single buffer gowin.c's upload loop passes to
// mcu_hw_jtag_data()/tuh_ftdi_write() in one call - currently the
// 512-byte "uint8_t buffer[512]" read chunk in gowin_upload_core_bin()
// and gowin_upload_core_fs(). tuh_ftdi_write() fails cleanly (returns
// false, which gowin.c already treats as an upload error) if this is
// ever too small, rather than silently truncating - but if either
// size changes independently, update the other to match.
// Raised from the original 512 (not a hardware/protocol limit - the
// MPSSE length field is 16-bit, and a USB bulk xfer call can be any
// size, the controller/driver splits it into max-packet-size packets
// automatically) to cut the number of separate blocking USB
// transactions needed for a given file size, each of which currently
// costs its own full round-trip wait. Untested on real hardware as
// of this change (built during a session where no BOOTSEL cycle was
// possible) - if core loads come out slower or fail after this, the
// first thing to try is reverting this single value back to 512.
#ifndef CFG_TUH_FTDI_EP_BUFSIZE
#define CFG_TUH_FTDI_EP_BUFSIZE 4096
#endif

// MPSSE opcodes the JTAG transport in mcu_hw.c builds raw command
// bytes with directly (see mcu_hw_jtag_tms()/mcu_hw_jtag_data() under
// USE_USB_JTAG). Kept here, not duplicated, since ftdi_host.c's own
// one-time GPIO init sequence uses the same set.
#define MPSSE_SET_BITS_LOW        0x80
#define MPSSE_SET_BITS_HIGH       0x82
#define MPSSE_CLOCK_TMS_WITH_READ 0x6B
// the Tang Nano's BL616 bridge only correctly samples TDO for 0x6B
// when len==1 (the last-DR-bit-during-TMS-transition trick) - every
// multi-bit TMS sequence must use this no-read opcode instead, or the
// read comes back all zeros. See mcu_hw_jtag_tms()'s own comment and
// a captured trace / write_trace.log for how this was
// confirmed against both a real openFPGALoader capture and an
// earlier validated prototype.
#define MPSSE_CLOCK_TMS_NO_READ   0x4B
#define MPSSE_CLOCK_BYTES_OUT     0x19 // -ve edge, LSB first, write only
#define MPSSE_CLOCK_BYTES_RW      0x39 // -ve edge, LSB first, write+read
#define MPSSE_CLOCK_BITS_OUT      0x1B // -ve edge, LSB first, write only, 1-8 bits
#define MPSSE_CLOCK_BITS_RW       0x3B // -ve edge, LSB first, write+read, 1-8 bits
#define MPSSE_SEND_IMMEDIATE      0x87
#define MPSSE_SET_TCK_DIVISOR     0x86

typedef struct {
  uint8_t dev_addr;
  uint8_t ep_in;
  uint8_t ep_out;
  uint16_t ep_in_size;
  uint16_t ep_out_size;

  // true once the FTDI control-transfer init sequence (reset, set
  // latency timer, enable MPSSE mode) and the one-time MPSSE GPIO
  // init (SET_BITS_LOW/HIGH) have both completed
  bool mounted;

  // true while the one-time MPSSE GPIO init bulk write (sent from
  // set_config()) is outstanding - lets xfer_cb() recognize this
  // specific completion and finish mounting, since set_config() runs
  // as a USB host task callback and must not block waiting for it
  // (see tuh_ftdi_write()'s blocking idiom, which is NOT safe to use
  // from here)
  volatile bool init_pending;

  // synchronous bulk-in wait state, see tuh_ftdi_read()
  volatile bool rx_busy;
  volatile bool rx_ok;
  volatile uint32_t rx_got;
  uint8_t rx_raw_buf[CFG_TUH_FTDI_EP_BUFSIZE];

  // synchronous bulk-out wait state, see tuh_ftdi_write()
  volatile bool tx_busy;
  volatile bool tx_ok;
} ftdih_interface_t;

extern usbh_class_driver_t const usbh_ftdi_driver;

// True once the Tang Nano's onboard bridge has been found, opened and
// put into MPSSE mode and is ready to accept JTAG commands.
bool tuh_ftdi_mounted(void);

// Send len bytes of already-MPSSE-encoded command/data bytes over the
// bulk OUT endpoint. Blocks until the transfer completes. Must not be
// called from the USB host task itself (same constraint as
// mcu_hw_usb_sector_read() elsewhere in this project).
bool tuh_ftdi_write(const uint8_t *data, uint16_t len);

// Read exactly len bytes of real payload over the bulk IN endpoint,
// stripping the FTDI 2-byte modem status header that prefixes every
// underlying USB packet. Blocks until available. len must fit within
// a single USB packet's worth of real payload (packet size - 2) -
// always true here since every JTAG register we read is at most 4
// bytes, so no multi-packet reassembly is implemented.
bool tuh_ftdi_read(uint8_t *data, uint16_t len);

#ifdef __cplusplus
}
#endif

#endif /* _TUSB_FTDI_HOST_H_ */
