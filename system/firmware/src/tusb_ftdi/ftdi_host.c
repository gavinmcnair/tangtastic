/*
  ftdi_host.c

  TinyUSB host driver for the Tang Nano 20K's onboard BL616 JTAG
  bridge (FTDI FT2232H-compatible, VID:PID 0403:6010, MPSSE protocol).
  See ftdi_host.h for background.
*/

#include "tusb_option.h"

#if (TUSB_OPT_HOST_ENABLED && CFG_TUH_FTDI)

#include <string.h>

#include <FreeRTOS.h>
#include <task.h>

#include "pico/time.h"

#include "host/usbh.h"
#include "host/usbh_pvt.h"

#include "ftdi_host.h"

// defined in mcu_hw.c; non-NULL while the PIO-USB host background
// task is running and already pumping tuh_task() on its own - see the
// blocking-wait idiom in ftdi_bulk_write_sync()/tuh_ftdi_read() below,
// which mirrors mcu_hw_usb_sector_read()'s identical pattern elsewhere
// in this project
extern TaskHandle_t pio_usb_task_handle;

// FTDI vendor control requests (bRequest values), see libftdi's ftdi.h
#define FTDI_SIO_RESET_REQUEST          0x00
#define FTDI_SIO_SET_BITMODE_REQUEST    0x0B
#define FTDI_SIO_SET_LATENCY_TIMER_REQ  0x09

#define FTDI_BITMODE_RESET  0x00
#define FTDI_BITMODE_MPSSE  0x02

// MPSSE opcodes (MPSSE_SET_BITS_LOW etc.) now live in ftdi_host.h,
// shared with mcu_hw.c's own JTAG transport functions.

// Interface A only (bInterfaceNumber 0): the Tang Nano's BL616 bridge
// exposes a second interface for a UART console, which we don't want.
#define FTDI_VID 0x0403
#define FTDI_PID 0x6010
#define FTDI_INTERFACE_A 0

static ftdih_interface_t _interfaces[CFG_TUH_FTDI];

TU_ATTR_ALWAYS_INLINE static inline ftdih_interface_t *get_interface(uint8_t dev_addr) {
  for(int i=0;i<CFG_TUH_FTDI;i++)
    if(_interfaces[i].dev_addr == dev_addr)
      return &_interfaces[i];

  return NULL;
}

// a free (not-yet-claimed) slot, found via dev_addr == 0
static ftdih_interface_t *get_free_interface(void) {
  return get_interface(0);
}

static bool ftdi_ctrl_write(uint8_t daddr, uint8_t cmd, uint16_t value,
                            tuh_xfer_cb_t complete_cb, uintptr_t user_data) {
  tusb_control_request_t const request = {
    .bmRequestType_bit = {
      .recipient = TUSB_REQ_RCPT_DEVICE,
      .type      = TUSB_REQ_TYPE_VENDOR,
      .direction = TUSB_DIR_OUT
    },
    .bRequest = cmd,
    .wValue   = tu_htole16(value),
    .wIndex   = tu_htole16(FTDI_INTERFACE_A + 1), // FTDI index is 1-based
    .wLength  = 0
  };

  tuh_xfer_t xfer = {
    .daddr       = daddr,
    .ep_addr     = 0,
    .setup       = &request,
    .buffer      = NULL,
    .complete_cb = complete_cb,
    .user_data   = user_data
  };

  return tuh_control_xfer(&xfer);
}

//--------------------------------------------------------------------+
// USBH API
//--------------------------------------------------------------------+
bool ftdih_init(void) {
  tu_memclr(_interfaces, sizeof(_interfaces));
  return true;
}

uint16_t ftdih_open(__attribute__((unused)) uint8_t rhport, uint8_t dev_addr,
                     tusb_desc_interface_t const *desc_itf, __attribute__((unused)) uint16_t max_len) {
  TU_VERIFY(dev_addr <= CFG_TUH_DEVICE_MAX, 0);

  TU_VERIFY(0xff == desc_itf->bInterfaceClass, 0);
  TU_VERIFY(0xff == desc_itf->bInterfaceSubClass, 0);
  TU_VERIFY(FTDI_INTERFACE_A == desc_itf->bInterfaceNumber, 0);

  uint16_t pid, vid;
  tuh_vid_pid_get(dev_addr, &vid, &pid);
  TU_VERIFY(vid == FTDI_VID && pid == FTDI_PID, 0);

  TU_LOG2("[%u] FTDI opening Interface %u\r\n", dev_addr, desc_itf->bInterfaceNumber);

  ftdih_interface_t *itf = get_free_interface();
  TU_VERIFY(itf, 0);

  // itf->dev_addr (which marks this slot as claimed - see
  // get_free_interface()'s "free via dev_addr == 0" comment above)
  // is set only after every endpoint is opened successfully, not
  // before: TU_ASSERT below bails out with an early return on
  // failure, and with CFG_TUH_FTDI == 1 there's no other interface
  // slot to fall back to, so claiming it early would leave this the
  // only slot permanently marked "in use" with no corresponding
  // ftdih_close() ever called to free it again
  itf->mounted = false;

  const uint16_t drv_len = (uint16_t)(sizeof(tusb_desc_interface_t) +
                                      desc_itf->bNumEndpoints * sizeof(tusb_desc_endpoint_t));

  uint8_t const *p_desc = (uint8_t const *)desc_itf;
  p_desc = tu_desc_next(p_desc);

  for(uint8_t i = 0; i < desc_itf->bNumEndpoints; i++) {
    const tusb_desc_endpoint_t *desc_ep = (const tusb_desc_endpoint_t *)p_desc;
    TU_ASSERT(TUSB_DESC_ENDPOINT == desc_ep->bDescriptorType, 0);
    TU_ASSERT(tuh_edpt_open(dev_addr, desc_ep), 0);

    if(tu_edpt_dir(desc_ep->bEndpointAddress) == TUSB_DIR_IN) {
      itf->ep_in = desc_ep->bEndpointAddress;
      itf->ep_in_size = tu_edpt_packet_size(desc_ep);
    } else {
      itf->ep_out = desc_ep->bEndpointAddress;
      itf->ep_out_size = tu_edpt_packet_size(desc_ep);
    }
    p_desc = tu_desc_next(p_desc);
  }

  itf->dev_addr = dev_addr;
  return drv_len;
}

// one-time control-transfer init sequence, see libftdi's ftdi_usb_reset()/
// ftdi_set_bitmode()/ftdi_set_latency_timer() for the reference sequence
static const struct {
  uint8_t cmd;
  uint16_t value;
} ftdi_setup_cmds[] = {
  { FTDI_SIO_RESET_REQUEST,         0x0000 },                               // reset
  { FTDI_SIO_SET_BITMODE_REQUEST,   0x0000 },                               // bitmask=0, mode=RESET
  { FTDI_SIO_SET_LATENCY_TIMER_REQ, 0x0002 },                                // 2ms latency timer
  { FTDI_SIO_SET_BITMODE_REQUEST,   (uint16_t)(0x00FB | (FTDI_BITMODE_MPSSE << 8)) }, // bitmask=0xFB, mode=MPSSE
};
#define FTDI_SETUP_CMD_COUNT (sizeof(ftdi_setup_cmds)/sizeof(ftdi_setup_cmds[0]))

// one-time MPSSE GPIO init, matches the cable-specific sequence captured
// from a real openFPGALoader run against this exact bridge (see
// gowin.c/mcu_hw.c comments for the full trace this was derived from)
static const uint8_t ftdi_mpsse_init[] = {
  MPSSE_SET_TCK_DIVISOR, 0x00, 0x00,
  MPSSE_SET_BITS_LOW,  0x08, 0x0b,
  MPSSE_SET_BITS_HIGH, 0x08, 0x0b,
};

static void process_set_config(tuh_xfer_t *xfer) {
  ftdih_interface_t *itf = get_interface(xfer->daddr);
  TU_VERIFY(itf, );

  uint32_t step = xfer->user_data;

  if(step < FTDI_SETUP_CMD_COUNT) {
    // if the transfer fails to even start, process_set_config() is
    // never called again for this chain (its completion callback is
    // what would normally re-invoke it) - without checking this,
    // usbh_driver_set_config_complete() would never be called and
    // this device's USB configuration stalls forever with no error
    if(!ftdi_ctrl_write(itf->dev_addr, ftdi_setup_cmds[step].cmd, ftdi_setup_cmds[step].value,
                        process_set_config, step + 1)) {
      TU_LOG2("[%u] FTDI setup cmd %u failed to start\r\n", itf->dev_addr, (unsigned)step);
      usbh_driver_set_config_complete(itf->dev_addr, 0);
    }
    return;
  }

  // control-transfer chain done. Do the one-time MPSSE GPIO init as a
  // plain non-blocking claim+xfer (NOT the blocking tuh_ftdi_write()
  // helper: this function runs as a USB host task callback, and
  // blocking/spinning tuh_task() from inside it would be the same
  // reentrancy hazard mcu_hw_usb_sector_read()'s own comment warns
  // about elsewhere in this project). Completion is picked up by
  // ftdih_xfer_cb() below via itf->init_pending, which finishes
  // mounting.
  if(!usbh_edpt_claim(itf->dev_addr, itf->ep_out) ||
     !usbh_edpt_xfer(itf->dev_addr, itf->ep_out, (uint8_t*)ftdi_mpsse_init, sizeof(ftdi_mpsse_init))) {
    TU_LOG2("[%u] FTDI MPSSE init bulk write failed to start\r\n", itf->dev_addr);
    usbh_driver_set_config_complete(itf->dev_addr, 0);
    return;
  }
  itf->init_pending = true;
}

bool ftdih_set_config(uint8_t dev_addr, __attribute__((unused)) uint8_t itf_num) {
  tuh_xfer_t fake_xfer = { .daddr = dev_addr, .user_data = 0 };
  process_set_config(&fake_xfer);
  return true;
}

bool ftdih_xfer_cb(uint8_t dev_addr, uint8_t ep_addr, xfer_result_t result, uint32_t xferred_bytes) {
  ftdih_interface_t *itf = get_interface(dev_addr);
  TU_VERIFY(itf, false);

  if(tu_edpt_dir(ep_addr) == TUSB_DIR_OUT) {
    if(itf->init_pending) {
      // completion of the one-time MPSSE init write from set_config()
      itf->init_pending = false;
      itf->mounted = (result == XFER_RESULT_SUCCESS);
      TU_LOG2("[%u] FTDI bridge %s\r\n", itf->dev_addr, itf->mounted ? "mounted" : "failed to mount");
      usbh_driver_set_config_complete(itf->dev_addr, 0);
      return true;
    }
    itf->tx_ok = (result == XFER_RESULT_SUCCESS);
    itf->tx_busy = false;
  } else {
    itf->rx_got = xferred_bytes;
    itf->rx_ok = (result == XFER_RESULT_SUCCESS);
    itf->rx_busy = false;
  }

  return true;
}

void ftdih_close(uint8_t dev_addr) {
  ftdih_interface_t *itf = get_interface(dev_addr);
  TU_VERIFY(itf, );

  tu_memclr(itf, sizeof(ftdih_interface_t));
}

#ifndef DRIVER_NAME
#if CFG_TUSB_DEBUG >= CFG_TUH_LOG_LEVEL
  #define DRIVER_NAME(_name)    .name = _name,
#else
  #define DRIVER_NAME(_name)
#endif
#endif

usbh_class_driver_t const usbh_ftdi_driver = {
  DRIVER_NAME("FTDI")
  .init       = ftdih_init,
  .open       = ftdih_open,
  .set_config = ftdih_set_config,
  .xfer_cb    = ftdih_xfer_cb,
  .close      = ftdih_close
};

//--------------------------------------------------------------------+
// Public synchronous API (see ftdi_host.h)
//--------------------------------------------------------------------+

// This is the same "fire the async transfer, then spin tuh_task() until
// a volatile flag clears" idiom mcu_hw_usb_sector_read() already uses
// elsewhere in this project for MSC reads. Must not be called from the
// USB host task itself.
//
// Bounded by FTDI_XFER_TIMEOUT_MS: if the bridge disconnects or stalls
// mid-transfer, ftdih_xfer_cb() never fires and an unbounded wait here
// would hang the calling task (and therefore the whole core-upload
// attempt, with no way to recover) forever. On timeout this returns
// false like any other failure; it does not force-release the
// endpoint claim, since the transfer may yet complete late and
// ftdih_xfer_cb() will clean up normally when it does - a subsequent
// call simply fails fast at usbh_edpt_claim() until then, rather than
// also hanging.
#define FTDI_XFER_TIMEOUT_MS 1000

static bool ftdi_bulk_write_sync(ftdih_interface_t *itf, const uint8_t *data, uint16_t len) {
  static uint8_t tx_buf[CFG_TUH_FTDI_EP_BUFSIZE];
  if(len > sizeof(tx_buf)) return false;
  memcpy(tx_buf, data, len);

  if(!usbh_edpt_claim(itf->dev_addr, itf->ep_out)) return false;

  itf->tx_busy = true;
  itf->tx_ok = false;
  if(!usbh_edpt_xfer(itf->dev_addr, itf->ep_out, tx_buf, len)) {
    usbh_edpt_release(itf->dev_addr, itf->ep_out);
    itf->tx_busy = false;
    return false;
  }

  absolute_time_t deadline = make_timeout_time_ms(FTDI_XFER_TIMEOUT_MS);
  while(itf->tx_busy) {
    if(!pio_usb_task_handle)
      tuh_task();
    if(time_reached(deadline)) {
      TU_LOG2("FTDI: bulk write timed out\r\n");
      return false;
    }
  }

  return itf->tx_ok;
}

static ftdih_interface_t *get_mounted_interface(void) {
  // dev_addr 0 means never opened; guard that case explicitly
  for(int i=0;i<CFG_TUH_FTDI;i++)
    if(_interfaces[i].dev_addr && _interfaces[i].mounted)
      return &_interfaces[i];
  return NULL;
}

bool tuh_ftdi_mounted(void) {
  return get_mounted_interface() != NULL;
}

bool tuh_ftdi_write(const uint8_t *data, uint16_t len) {
  ftdih_interface_t *itf = get_mounted_interface();
  if(!itf) return false;
  return ftdi_bulk_write_sync(itf, data, len);
}

bool tuh_ftdi_read(uint8_t *data, uint16_t len) {
  ftdih_interface_t *itf = get_mounted_interface();
  if(!itf) return false;

  absolute_time_t deadline = make_timeout_time_ms(FTDI_XFER_TIMEOUT_MS);
  uint16_t got_real = 0;

  // The bridge prepends its own 2-byte modem-status header to EVERY
  // USB packet it actually sends, not just the first one of a
  // logical read - and a packet shorter than the endpoint's max
  // packet size legally ends a USB bulk transfer right there (that's
  // the USB spec, not a bug), so the header and the real data can
  // arrive as two separate completions instead of one. The previous
  // single-shot version only ever saw that first short packet (2
  // header bytes, 0 real bytes) and gave up - confirmed on real
  // hardware via the "data combined read fail" trace this was
  // debugged from. Loop instead, stripping a fresh 2-byte header out
  // of each chunk, until every real byte requested has actually
  // arrived or the deadline expires.
  while(got_real < len) {
    uint16_t chunk_real_wanted = (uint16_t)(len - got_real);
    uint16_t chunk_request = (uint16_t)(chunk_real_wanted + 2);
    if(chunk_request > sizeof(itf->rx_raw_buf)) chunk_request = sizeof(itf->rx_raw_buf);

    if(!usbh_edpt_claim(itf->dev_addr, itf->ep_in)) return false;

    itf->rx_busy = true;
    itf->rx_ok = false;
    if(!usbh_edpt_xfer(itf->dev_addr, itf->ep_in, itf->rx_raw_buf, chunk_request)) {
      usbh_edpt_release(itf->dev_addr, itf->ep_in);
      itf->rx_busy = false;
      return false;
    }

    while(itf->rx_busy) {
      if(!pio_usb_task_handle)
        tuh_task();
      if(time_reached(deadline)) {
        TU_LOG2("FTDI: bulk read timed out\r\n");
        return false;
      }
    }

    // fewer than the 2-byte header itself is never valid - treat it
    // as a real failure rather than looping forever on garbage
    if(!itf->rx_ok || itf->rx_got < 2) {
      TU_LOG2("FTDI: bulk read chunk too short\r\n");
      return false;
    }

    uint16_t chunk_real_got = (uint16_t)(itf->rx_got - 2);
    if(chunk_real_got > chunk_real_wanted) chunk_real_got = chunk_real_wanted; // defensive
    if(chunk_real_got > 0) {
      memcpy(data + got_real, itf->rx_raw_buf + 2, chunk_real_got);
      got_real = (uint16_t)(got_real + chunk_real_got);
    }
    // chunk_real_got == 0 (a status-only packet, nothing new yet) is
    // not an error - just loop again and poll for more, bounded by
    // the same overall deadline above
  }

  return true;
}

#endif
