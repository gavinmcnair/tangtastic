/*
  mcu_hw.c - MiSTeryNano FPGA companion hardware driver for rp2040
*/

#include <FreeRTOS.h>
#include <task.h>
#include <semphr.h>
#include <timers.h>
#include <malloc.h>

#include "pico/stdlib.h"

#include <stdio.h>
#include <strings.h>
#include <ff.h>
#include "tusb.h"
#include "pico/multicore.h"
#include "hardware/clocks.h"
#include "hardware/flash.h"
#include "../usb_controller_maps.h"

#include "../debug.h"
#include "../config.h"
#include "../spi.h"
#include "../sysctrl.h"
#include "../sdc.h"
#ifdef MCU_HW_SPI_BULK
#include "../sdc_bulk.h"
extern uint32_t mcu_hw_pipe_stack_least;
extern unsigned mcu_hw_spi_dma_late;
#endif
#include "../ftpd.h"
#include "../inifile.h"
#include "../at_wifi.h"
#include "../inifile.h"
#include "../menu.h"
// FreeRTOS's count for the tasks' shares of the time (FreeRTOSConfig.h)
unsigned long mcu_hw_run_time_us(void) { return time_us_32(); }
#include "../gowin.h"

#include <stdarg.h>
#include "../mcu_hw.h"
#include "../hid.h"

#ifdef ENABLE_BLUETOOTH
#include "../bluetooth.h"
#endif

#ifndef MISTLE_BOARD
#error "No MiSTle board type specified!"
#endif

#if MISTLE_BOARD == 0
#warning "Building for Raspberry Pi Pico or Pico-W"
#elif MISTLE_BOARD == 1
#warning "Building for Raspberry Pi Pico2 or Pico2-W"
#elif MISTLE_BOARD == 2
#warning "Building for Waveshare RP2040-Zero"
#include "../jtag.h"
#elif MISTLE_BOARD == 3
#warning "Building for MiSTeryShield20k-Lite"
#elif MISTLE_BOARD == 4
#warning "Building for MiSTeryDev20k"
#include "../jtag.h"
#include "./sdio.h"
#elif MISTLE_BOARD == 5
#warning "Building for MiSTeryShieldPicoTN20k"
#include "../jtag.h"
#include "pio_jtag.h"
#elif MISTLE_BOARD == 6
#warning "Building for GW3A/GW5A DEV 25K"
#include "../jtag.h"
#include "pio_jtag.h"
#else
#error "Not a supported MiSTle board!"
#endif

#if MISTLE_BOARD == 4 || MISTLE_BOARD == 6
// FPGA JTAG pins
#define PIN_JTAG_TDI  12   // pin 15, gpio 12
#define PIN_JTAG_TMS  13   // pin 16, gpio 13
#define PIN_JTAG_TDO  14   // pin 17, gpio 14
#define PIN_JTAG_TCK  15   // pin 18, gpio 15

// special FPGA configuration pins
#define PIN_nCFG      21   // pin 32, PIO21
#define PIN_MODE0     23   // pin 35, PIO23
#define PIN_MODE1     24   /* pin 36, PIO24 */
#elif MISTLE_BOARD == 5
// FPGA JTAG pins
#define PIN_JTAG_TDI  12   // physical pin 16, gpio 12
#define PIN_JTAG_TMS  13   // physical pin 17, gpio 13
#define PIN_JTAG_TDO  14   // physical pin 19, gpio 14
#define PIN_JTAG_TCK  15   // physical pin 20, gpio 15
#endif

#if MISTLE_BOARD == 2
// the waveshare mini does not expose the default spi0 pins, so we need
// to specify them
#define SPI_RX_PIN     4
#define SPI_SCK_PIN    6
#define SPI_TX_PIN     7
#define SPI_CSN_PIN    5
#define SPI_IRQ_PIN    8
#define SPI_BUS     spi0
#define PIN_JTAG_TDI   9
#define PIN_JTAG_TMS  10
#define PIN_JTAG_TDO  11
#define PIN_JTAG_TCK  12
#define WS2812_PIN    16
#else
// the regular pi pico uses spi0 by default
#define SPI_RX_PIN   PICO_DEFAULT_SPI_RX_PIN
#define SPI_SCK_PIN  PICO_DEFAULT_SPI_SCK_PIN
#define SPI_TX_PIN   PICO_DEFAULT_SPI_TX_PIN
#define SPI_CSN_PIN  PICO_DEFAULT_SPI_CSN_PIN
#define SPI_IRQ_PIN  22
#define SPI_BUS      spi_default

// the resular pi pico uses GPIO4, 5 and 6 for status
// indicator leds. These are e.g. present on the
// PiPico shield

#define LED_MOUSE_PIN    4
#define LED_KEYBOARD_PIN 5
#define LED_JOYSTICK_PIN 6
#endif

#ifdef ENABLE_WIFI
#warning "WiFi support enabled"
#else
#warning "WiFi support disabled"
#endif

#ifdef ENABLE_BLUETOOTH
#ifndef ENABLE_WIFI
#error "Bluetooth needs WiFi to be enabled!"
#endif
#warning "Bluetooth support enabled"
#else
#warning "Bluetooth support disabled"
#endif

#ifdef WS2812_PIN
#include "ws2812.pio.h"
#endif

/* ======================================================================== */
/* ===============                USB                        ============== */
/* ======================================================================== */

#include "tusb.h"
#include "../hid.h"
#include "../hidparser.h"

#include "tusb_option.h"
#ifndef TUSB_VERSION_NUMBER
#error "Cannot determine TinyUSB version!"
#endif

#if TUSB_VERSION_NUMBER < 2000
#error "Please update your TinyUSB installation!"
#endif

#include "tusb_config.h"
#if defined(WS2812_PIN) && CFG_TUH_RPI_PIO_USB == 1
#error "WS2812B and PIO USB cannot be used simultaneously!"
#endif

static struct {
  uint8_t dev_addr;
  uint8_t instance;
  hid_state_t state;
  hid_report_t rep;
} hid_device[MAX_HID_DEVICES];

static struct {
  uint8_t dev_addr;
  uint8_t instance;
  uint8_t js_index;
  uint8_t state;
  uint8_t state_x;
  uint8_t state_y;
  uint8_t state_btn_extra;

  UsbGamepadMap *map;
  bool map_found;
  bool map_checked;
} xbox_state[MAX_XBOX_DEVICES];

CFG_TUH_MEM_SECTION struct {
  TUH_EPBUF_TYPE_DEF(tusb_desc_device_t, device);
  TUH_EPBUF_DEF(serial, 64*sizeof(uint16_t));
  TUH_EPBUF_DEF(buf, 128*sizeof(uint16_t));
} desc;

TaskHandle_t pio_usb_task_handle = NULL;
#ifdef ENABLE_CORE_SWITCH
static volatile bool usb_park_wanted, usb_parked;
// the core is there to be talked to; see mcu_hw_core_link()
static volatile bool core_link = true;
static TaskHandle_t parked_usb_task;
#endif
#if !defined(USE_USB_JTAG)
extern void usb_jtag_poll(void);
#endif
static void pio_usb_task(__attribute__((unused)) void *parms) {
  // mark all hid and xbox entries as unused
  for(int i=0;i<MAX_HID_DEVICES;i++)
    hid_device[i].dev_addr = 0xff;

  for(int i=0;i<MAX_XBOX_DEVICES;i++)
    xbox_state[i].dev_addr = 0xff;

  while(1) {
#ifdef ENABLE_CORE_SWITCH
    // between calls of tuh_task() nothing is held: a safe place to wait while
    // the session task runs the USB host for a load (mcu_hw_usb_park())
    while(usb_park_wanted) {
      usb_parked = true;
      vTaskDelay(1);
    }
    usb_parked = false;
#endif
    for(int i=0;i<100;i++) {
      tuh_task();
      // usb_jtag.c/usb_descriptors.c (the device-mode FTDI-emulation
      // bridge letting a PC drive this board's own GPIO JTAG pins)
      // aren't built under USE_USB_JTAG - see CMakeLists.txt - so
      // there's no device-mode role to service here in that config
#if (MISTLE_BOARD == 2) || (MISTLE_BOARD == 4) || (MISTLE_BOARD == 5) || (MISTLE_BOARD == 6)
#if !defined(USE_USB_JTAG)
      tud_task();
      usb_jtag_poll();
#endif
#endif
    }
    vTaskDelay(pdMS_TO_TICKS(1));
  }
}

uint8_t byteScaleAnalog(int16_t xbox_val)
{
  // Scale the xbox value from [-32768, 32767] to [1, 255]
  // Offset by 32768 to get in range [0, 65536], then divide by 256 to get in range [1, 255]
  uint8_t scale_val = (xbox_val + 32768) / 256;
  if (scale_val == 0) return 1;
  return scale_val;
}

bool mcu_hw_hid_present(void) {
  for(int idx=0;idx<MAX_HID_DEVICES;idx++) {
    if(hid_device[idx].dev_addr != 0xff) {    
      if(hid_device[idx].rep.type == REPORT_TYPE_KEYBOARD) return true;
      if(hid_device[idx].rep.type == REPORT_TYPE_JOYSTICK) return true;
    }
  }
    
  for(int idx=0;idx<MAX_XBOX_DEVICES;idx++)
    if(xbox_state[idx].dev_addr != 0xff)
      return true;
    
  return false;
}

// check for presence of usb devices and drive leds accordingly
static void usb_check_devices(void) {
#ifdef LED_MOUSE_PIN
  int mice = 0;
#endif
#ifdef LED_KEYBOARD_PIN
  int keyboards = 0;
#endif
#ifdef LED_JOYSTICK_PIN
  int joysticks = 0;
#endif
  
  for(int idx=0;idx<MAX_HID_DEVICES;idx++) {
    if(hid_device[idx].dev_addr != 0xff) {    
#ifdef LED_MOUSE_PIN
      if(hid_device[idx].rep.type == REPORT_TYPE_MOUSE)    mice++;
#endif
#ifdef LED_KEYBOARD_PIN
      if(hid_device[idx].rep.type == REPORT_TYPE_KEYBOARD) keyboards++;
#endif
#ifdef LED_JOYSTICK_PIN
      if(hid_device[idx].rep.type == REPORT_TYPE_JOYSTICK) joysticks++;
#endif
    }
  }
    
#ifdef LED_JOYSTICK_PIN
  for(int idx=0;idx<MAX_XBOX_DEVICES;idx++)
    if(xbox_state[idx].dev_addr != 0xff)
      joysticks++;
#endif
  
#ifdef LED_MOUSE_PIN
  gpio_put(LED_MOUSE_PIN, mice);
#endif
  
#ifdef LED_KEYBOARD_PIN
  gpio_put(LED_KEYBOARD_PIN, keyboards);
#endif
  
#ifdef LED_JOYSTICK_PIN
  gpio_put(LED_JOYSTICK_PIN, joysticks);
#endif  

  // Redraw OSD whenever the USB LEDs are being updated
  // as the presence of a keyboard may have chaned which in
  // turn is reflected by the 'X' icon on the main OSD title
  menu_notify(MENU_EVENT_NONE);
}

//--------------------------------------------------------------------+
// String Descriptor Helper
//--------------------------------------------------------------------+
static void _convert_utf16le_to_utf8(const uint16_t* utf16, size_t utf16_len, uint8_t* utf8, size_t utf8_len) {
  // TODO: Check for runover.
  (void) utf8_len;
  // Get the UTF-16 length out of the data itself.

  for (size_t i = 0; i < utf16_len; i++) {
    uint16_t chr = utf16[i];
    if (chr < 0x80) {
      *utf8++ = chr & 0xffu;
    } else if (chr < 0x800) {
      *utf8++ = (uint8_t) (0xC0 | (chr >> 6 & 0x1F));
      *utf8++ = (uint8_t) (0x80 | (chr >> 0 & 0x3F));
    } else {
      // TODO: Verify surrogate.
      *utf8++ = (uint8_t) (0xE0 | (chr >> 12 & 0x0F));
      *utf8++ = (uint8_t) (0x80 | (chr >> 6 & 0x3F));
      *utf8++ = (uint8_t) (0x80 | (chr >> 0 & 0x3F));
    }
    // TODO: Handle UTF-16 code points that take two entries.
  }
}

// Count how many bytes a utf-16-le encoded string will take in utf-8.
static int _count_utf8_bytes(const uint16_t* buf, size_t len) {
  size_t total_bytes = 0;
  for (size_t i = 0; i < len; i++) {
    uint16_t chr = buf[i];
    if (chr < 0x80) {
      total_bytes += 1;
    } else if (chr < 0x800) {
      total_bytes += 2;
    } else {
      total_bytes += 3;
    }
    // TODO: Handle UTF-16 code points that take two entries.
  }
  return (int) total_bytes;
}

static void print_utf16(uint16_t* temp_buf, size_t buf_len) {
  if ((temp_buf[0] & 0xff) == 0) return;  // empty
  size_t utf16_len = ((temp_buf[0] & 0xff) - 2) / sizeof(uint16_t);
  size_t utf8_len = (size_t) _count_utf8_bytes(temp_buf + 1, utf16_len);
  _convert_utf16le_to_utf8(temp_buf + 1, utf16_len, (uint8_t*) temp_buf, sizeof(uint16_t) * buf_len);
  ((uint8_t*) temp_buf)[utf8_len] = '\0';

  usb_debugf("%s", (char*) temp_buf);
}

// Lookup if there is a map for current gamepad
static const UsbGamepadMap *find_usb_gamepad_map(uint16_t vid,
                                          uint16_t pid,
                                          int version_optional)
{
  /*
   * Selection order:
   *   1. exact VID/PID/bcdDevice match,
   *   2. VID/PID entry with version == 0 (generic/default SDL entry),
   *   3. first VID/PID entry as a deterministic last-resort fallback.
   *
   * The old code only populated fallback when version_optional < 0.  The
   * normal caller always passes bcdDevice, so a missing exact version could
   * never fall back and the SDL map was silently disabled.
   */
  const UsbGamepadMap *first_vid_pid = NULL;
  const UsbGamepadMap *version_zero = NULL;

  for (size_t i = 0; i < kUsbGamepadMapsCount; i++)
  {
    const UsbGamepadMap *m = &kUsbGamepadMaps[i];

    if (m->vid != vid || m->pid != pid)
      continue;

    if (!first_vid_pid)
      first_vid_pid = m;

    if (!version_zero && m->version == 0)
      version_zero = m;

    if (version_optional >= 0 &&
        m->version == (uint16_t)version_optional)
      return m;
  }

  if (version_zero)
    return version_zero;

  return first_vid_pid;
}

static void show_map(const UsbGamepadMap *map) {
  char str0[8], str1[8], str2[8], str3[8];
      
  if(map->btn_a>=0) sprintf(str0, " A=%d", map->btn_a); else str0[0] = '\0';      
  if(map->btn_b>=0) sprintf(str1, " B=%d", map->btn_b); else str1[0] = '\0';
  if(map->btn_x>=0) sprintf(str2, " X=%d", map->btn_x); else str2[0] = '\0';
  if(map->btn_y>=0) sprintf(str3, " Y=%d", map->btn_y); else str3[0] = '\0';            
  usb_debugf("  buttons:%s%s%s%s", str0, str1, str2, str3);
  
  if(map->axis_lx>=0 || map->axis_ly>=0) {
    if(map->axis_lx>=0) sprintf(str0, " LX=%d", map->axis_lx); else str0[0] = '\0';      
    if(map->axis_ly>=0) sprintf(str1, " LY=%d", map->axis_ly); else str1[0] = '\0';      
    usb_debugf("  analogue axes:%s%s", str0, str1);
  }
  
  if(map->dpad_axis_up>=0 || map->dpad_axis_down>=0 ||
     map->dpad_axis_left>=0 || map->dpad_axis_right >= 0) {
    
    if(map->dpad_axis_up>=0)
      sprintf(str0, " U=%d", map->dpad_axis_up); else str0[0] = '\0';      
    if(map->dpad_axis_down>=0)
      sprintf(str1, " D=%d", map->dpad_axis_down); else str1[0] = '\0';      
    if(map->dpad_axis_left>=0)
      sprintf(str2, " L=%d", map->dpad_axis_left); else str2[0] = '\0';      
    if(map->dpad_axis_right>=0)
      sprintf(str3, " R=%d", map->dpad_axis_right); else str3[0] = '\0';      
    
    usb_debugf("  dpad axes:%s%s%s%s", str0, str1, str2, str3);
  }
}
  
// English
#define LANGUAGE_ID 0x0409

void tuh_hid_mount_cb(uint8_t dev_addr, uint8_t instance, uint8_t const* desc_report, uint16_t desc_len) {
  // Interface protocol (hid_interface_protocol_enum_t)
  const char* protocol_str[] = { "None", "Keyboard", "Mouse" };
  uint8_t const itf_protocol = tuh_hid_interface_protocol(dev_addr, instance);

  uint16_t vid, pid;
  tuh_vid_pid_get(dev_addr, &vid, &pid);
  
  // check for Sony PS3 / Speedlink Competition Pro V3 (054c:0268)
  if (vid == 0x054c && pid == 0x0268) {
    static uint8_t const magic_init[] = { 0x42, 0x0c, 0x00, 0x00 };
    // We send a Set_Report (Feature) to activate the controller
    tuh_hid_set_report(dev_addr, instance, 0xf4, HID_REPORT_TYPE_FEATURE, (void*)magic_init, sizeof(magic_init));
    usb_debugf("PS3-Mode Joystick activated!\n");
   }

  uint8_t xfer_result = tuh_descriptor_get_device_sync(dev_addr, &desc.device, 18);
  if (XFER_RESULT_SUCCESS != xfer_result) {
    usb_debugf("Failed to get device descriptor");
  }

  usb_debugf("ID[%04x:%04x] [%u] HID Interface%u, Protocol = %s", desc.device.idVendor, desc.device.idProduct, dev_addr, instance, protocol_str[itf_protocol]);
  usb_debugf("Device Descriptor:");
  usb_debugf("  bLength             %u", desc.device.bLength);
  usb_debugf("  bDescriptorType     %u", desc.device.bDescriptorType);
  usb_debugf("  bcdUSB              %04x", desc.device.bcdUSB);
  usb_debugf("  bDeviceClass        %u", desc.device.bDeviceClass);
  usb_debugf("  bDeviceSubClass     %u", desc.device.bDeviceSubClass);
  usb_debugf("  bDeviceProtocol     %u", desc.device.bDeviceProtocol);
  usb_debugf("  bMaxPacketSize0     %u", desc.device.bMaxPacketSize0);
  usb_debugf("  idVendor            0x%04x", desc.device.idVendor);
  usb_debugf("  idProduct           0x%04x", desc.device.idProduct);
  usb_debugf("  bcdDevice           %04x", desc.device.bcdDevice);

  xfer_result = XFER_RESULT_FAILED;
  if (desc.device.iSerialNumber != 0) {
    xfer_result = tuh_descriptor_get_serial_string_sync(dev_addr, LANGUAGE_ID, desc.serial, sizeof(desc.serial));
  }
  if (XFER_RESULT_SUCCESS != xfer_result) {
    uint16_t* serial = (uint16_t*)(uintptr_t) desc.serial;

    serial[0] = (uint16_t)((TUSB_DESC_STRING << 8) | (2 * 1 + 2));
    serial[1] = '0'; // simply 0
    serial[2] = 0;
  }
  print_utf16((uint16_t*)(uintptr_t) desc.serial, sizeof(desc.serial)/2);

  usb_debugf("  iManufacturer       %u     ", desc.device.iManufacturer);
  if (desc.device.iManufacturer != 0) {
    xfer_result = tuh_descriptor_get_manufacturer_string_sync(dev_addr, LANGUAGE_ID, desc.buf, sizeof(desc.buf));
    if (XFER_RESULT_SUCCESS == xfer_result) {
      print_utf16((uint16_t*)(uintptr_t) desc.buf, sizeof(desc.buf)/2);
    }
  }

  usb_debugf("  iProduct            %u     ", desc.device.iProduct);
  if (desc.device.iProduct != 0) {
    xfer_result = tuh_descriptor_get_product_string_sync(dev_addr, LANGUAGE_ID, desc.buf, sizeof(desc.buf));
    if (XFER_RESULT_SUCCESS == xfer_result) {
      print_utf16((uint16_t*)(uintptr_t) desc.buf, sizeof(desc.buf)/2);
    }
  }
  usb_debugf("  iSerialNumber       %u     ", desc.device.iSerialNumber);
  usb_debugf("%s", (char*)desc.serial); // serial is already to UTF-8
  usb_debugf("  bNumConfigurations  %u", desc.device.bNumConfigurations);

  // search for a free hid entry
  int idx;
  for(idx=0;idx<MAX_HID_DEVICES && (hid_device[idx].dev_addr != 0xff);idx++);
  if(idx != MAX_HID_DEVICES) {
    usb_debugf("Using HID entry %d", idx);

    // Some device return broken hid descriptor reports. Just like the Linux
    // kernel we replace these.
    fix_report_descriptor(desc.device.idVendor, desc.device.idProduct, desc.device.bcdDevice, desc_report, desc_len);
    
    if(parse_report_descriptor(desc_report, desc_len, &hid_device[idx].rep, NULL)) {
      hid_device[idx].dev_addr = dev_addr;
      hid_device[idx].instance = instance;
      // this slot may have just held a different device type (the
      // .state union is only ever cleared field-by-field by whichever
      // device previously used it, not wholesale when freed) - zero
      // it before reinterpreting it as a new type, or stale bytes left
      // over from e.g. a joystick/mouse can be misread as already-held
      // PS2 keys/modifiers by a keyboard that reuses this slot and
      // disconnects before its first real report, sending kbd_release_all()
      // bogus break codes for keys that were never actually pressed
      memset(&hid_device[idx].state, 0, sizeof(hid_device[idx].state));
      if(hid_device[idx].rep.type == REPORT_TYPE_JOYSTICK) {
	      hid_device[idx].state.joystick.js_index = hid_allocate_joystick();
	      // no free joystick slot (all 8 taken) - drop this report
	      // rather than send an out-of-range index to the core over SPI
	      if(hid_device[idx].state.joystick.js_index == HID_JOYSTICK_NONE)
	        hid_device[idx].rep.type = REPORT_TYPE_NONE;
      }
    } else
      usb_debugf("Ignoring device");
  } else
    usb_debugf("Error, no more free HID entries");
  
  // idx == MAX_HID_DEVICES here means no free slot was found above
  // (the "no more free HID entries" case) - hid_device[] only has
  // MAX_HID_DEVICES elements, so hid_device[idx] below would read (and
  // the map_found/map_checked writes below would write) one element
  // past the end of the array. Pre-existing bug, not introduced by
  // this change, but this is exactly the branch that needed the guard.
  const UsbGamepadMap *map;
  if(idx != MAX_HID_DEVICES && hid_device[idx].rep.type == REPORT_TYPE_JOYSTICK)
  {
    // lookup for VID/PID/Version
    map = find_usb_gamepad_map(desc.device.idVendor, desc.device.idProduct, desc.device.bcdDevice);

    if (map)
    {
      usb_debugf("Found gamepad map: %s (VID=%04x PID=%04x VER=%04x)",
                 map->name, map->vid, map->pid, map->version);

      show_map(map);

      hid_device[idx].rep.map = map;
      hid_device[idx].rep.map_found = 1;
      hid_device[idx].rep.map_checked = 1;
    }
    else
    {
      usb_debugf("No map for VID=%04x PID=%04x, VERSION=%04x",desc.device.idVendor, desc.device.idProduct, desc.device.bcdDevice);
        hid_device[idx].rep.map = NULL;
        hid_device[idx].rep.map_found = 0;
        hid_device[idx].rep.map_checked = 1;
    }
  }

  // tuh_hid_report_received_cb() will be invoked when report is available
  if (!tuh_hid_receive_report(dev_addr, instance) ) 
    usb_debugf("Error: cannot request report");

  usb_check_devices();
}

// Invoked when device with hid interface is un-mounted
void tuh_hid_umount_cb(uint8_t dev_addr, uint8_t instance) {
  usb_debugf("[%u] HID Interface%u is unmounted", dev_addr, instance);

  // find matching hid report
  for(int idx=0;idx<MAX_HID_DEVICES;idx++) {
    if(hid_device[idx].dev_addr == dev_addr && hid_device[idx].instance == instance) {
      usb_debugf("releasing %d", idx);
      hid_device[idx].dev_addr = 0xff;
      if(hid_device[idx].rep.type == REPORT_TYPE_JOYSTICK)
	hid_release_joystick(hid_device[idx].state.joystick.js_index);
      if(hid_device[idx].rep.type == REPORT_TYPE_KEYBOARD) {
	// release any keys that were still held when the keyboard
	// disconnected, same reasoning as hid_release_joystick(): the
	// core only learns about key state changes, so an unplug or
	// glitch mid-keypress would otherwise leave it stuck down.
	// kbd_release_all() (not kbd_parse_usage_state()) specifically
	// because the latter routes "releases" to menu navigation
	// instead of real PS2 output whenever the OSD happens to be
	// open at disconnect time, which would miss this entirely.
	kbd_release_all(&hid_device[idx].state.kbd);
      }
      if(hid_device[idx].rep.type == REPORT_TYPE_MOUSE)
	mouse_release();
    }
  }
  usb_check_devices();
}

void tuh_hid_report_received_cb(uint8_t dev_addr, uint8_t instance, uint8_t const* report, uint16_t len) {
  //  usb_debugf("[%u] HID Interface%u %p/%d", dev_addr, instance, report, len);

  // find matching hid report
  for(int idx=0;idx<MAX_HID_DEVICES;idx++)
    if(hid_device[idx].dev_addr == dev_addr && hid_device[idx].instance == instance)
      hid_parse(&hid_device[idx].rep, &hid_device[idx].state, report, len);
  
  // continue to request to receive report
  if ( report && !tuh_hid_receive_report(dev_addr, instance) )
    usb_debugf("Error: cannot request report");
}

/* ========================================================================= */
/* =======                          SPI                                ===== */
/* ========================================================================= */
#include "pico/binary_info.h"
#include "hardware/spi.h"
#ifdef MCU_HW_SPI_BULK
#include "hardware/dma.h"
#include "hardware/irq.h"
#include "pio_usb_configuration.h"
#endif
#include "queue.h"

extern TaskHandle_t com_task_handle;
static SemaphoreHandle_t sem;

static void irq_handler(void) {
  if(gpio_get_irq_event_mask(SPI_IRQ_PIN) & GPIO_IRQ_LEVEL_LOW) {
    gpio_acknowledge_irq(SPI_IRQ_PIN, GPIO_IRQ_LEVEL_LOW);

    // Disable interrupt. It will be re-enabled by the com task
    gpio_set_irq_enabled(SPI_IRQ_PIN, GPIO_IRQ_LEVEL_LOW, false);
 
    if(com_task_handle) {
      BaseType_t xHigherPriorityTaskWoken = pdFALSE;
      vTaskNotifyGiveFromISR( com_task_handle, &xHigherPriorityTaskWoken );
      portYIELD_FROM_ISR( xHigherPriorityTaskWoken );
    }
  }
}

void mcu_hw_spi_init(void) {
  debugf("Initializing SPI");

  sem = xSemaphoreCreateMutex();

  // mode 1. 12 MHz: what this link has always run at (20 MHz was asked for, from
  // a 48 MHz peripheral clock)
  spi_init(SPI_BUS, MCU_HW_SPI_HZ);
  spi_set_format(SPI_BUS, 8, SPI_CPOL_0, SPI_CPHA_1, SPI_MSB_FIRST);
  
  debugf("  MISO = %d", SPI_RX_PIN);
  gpio_set_function(SPI_RX_PIN, GPIO_FUNC_SPI);
  debugf("  SCK  = %d", SPI_SCK_PIN);
  gpio_set_function(SPI_SCK_PIN, GPIO_FUNC_SPI);
  debugf("  MOSI = %d", SPI_TX_PIN);
  gpio_set_function(SPI_TX_PIN, GPIO_FUNC_SPI);
  
  // Chip select is active-low, so we'll initialise it to a driven-high state
  debugf("  CSn  = %d", SPI_CSN_PIN);
  gpio_init(SPI_CSN_PIN);
  gpio_set_dir(SPI_CSN_PIN, GPIO_OUT);
  gpio_put(SPI_CSN_PIN, 1);

  // The interruput input isn't strictly part of the SPI
  // The interrupt is active low on GP22
  debugf("  IRQn = %d", SPI_IRQ_PIN);

  // set handler but not enable yet as the main task may not be ready
  gpio_init(SPI_IRQ_PIN);
  gpio_set_dir(SPI_IRQ_PIN, GPIO_IN);
  gpio_pull_up(SPI_IRQ_PIN);
  gpio_add_raw_irq_handler(SPI_IRQ_PIN, irq_handler);  
}

void mcu_hw_irq_ack(void) {
  static bool first = true;
#ifdef ENABLE_CORE_SWITCH
  if(!core_link) return;
#endif

  if(first) {
    debugf("enable IRQ");
    irq_set_enabled(IO_IRQ_BANK0, true);
    first = false;
  }
  //  else debugf("re-enable IRQ");
  
  // re-enable the interrupt since it was now serviced outside the irq handler
  gpio_set_irq_enabled(SPI_IRQ_PIN, GPIO_IRQ_LEVEL_LOW, 1); 
}

#ifdef ENABLE_CORE_SWITCH
static bool spi_selected;       // only touched by whoever holds the mutex

#ifdef MCU_HW_SPI_FAST
static bool spi_by_hand;        // the SPI command has chosen
#endif
#ifdef MCU_HW_SPI_BULK
static unsigned menu_epoch, menu_loads;   // see mcu_hw_spi_menu_epoch()
#endif

void mcu_hw_core_link(bool up) {
  xSemaphoreTake(sem, 0xffffffffUL);      // no transfer is under way
  core_link = up;
  if(!up) gpio_set_irq_enabled(SPI_IRQ_PIN, GPIO_IRQ_LEVEL_LOW, false);
#ifdef MCU_HW_SPI_FAST
  if(!up) {                     // whatever comes next starts as it always has
    spi_by_hand = false;
    mcu_hw_spi_data_hz = MCU_HW_SPI_HZ;
    mcu_hw_spi_read_gap = 0;
  }
#endif
#ifdef MCU_HW_SPI_BULK
  if(!up) menu_epoch = 0;
#endif
  xSemaphoreGive(sem);
}

bool mcu_hw_core_link_up(void) { return core_link; }
#endif

void mcu_hw_spi_begin() {
  xSemaphoreTake(sem, 0xffffffffUL);      // wait forever
#ifdef ENABLE_CORE_SWITCH
  spi_selected = core_link;
  if(!spi_selected) return;
#endif
  gpio_put(SPI_CSN_PIN, 0);  // Active low
}

static volatile unsigned spi_releases;   // see trial_tick()
#ifdef MCU_HW_SPI_BULK
#include "hardware/watchdog.h"
static volatile bool trial_on;          // see fast_command()
#endif

// Before any restart that is asked for: the trial watch (see fast_command())
// sets the watchdog again every half second, which would take the restart's place.
static void trial_cancel(void) {
#ifdef MCU_HW_SPI_BULK
  if(trial_on) {
    trial_on = false;
    watchdog_disable();
  }
#endif
}

void mcu_hw_spi_end() {
  gpio_put(SPI_CSN_PIN, 1);
  spi_releases++;
  xSemaphoreGive(sem);
}

unsigned char mcu_hw_spi_tx_u08(unsigned char b) {
#ifdef ENABLE_CORE_SWITCH
  if(!spi_selected) return 0;
#endif
  unsigned char retval;  spi_write_read_blocking(SPI_BUS, &b, &retval, 1);
  return retval;
}

unsigned mcu_hw_spi_data_hz = MCU_HW_SPI_HZ, mcu_hw_spi_read_gap = 0;

// the menu core, 29 November 2026: no difference in 4000 sectors read at
// 19.2 MHz with a pause of 1, nor in 500 at 30 MHz (which this chip's clock
// makes 24); 2000 written at 19.2 MHz. The pause is the time the FPGA has to set
// up the next answer, in this chip's clocks (192 MHz)
#define MENU_SPI_HZ   19200000u
#define MENU_READ_GAP 1

void mcu_hw_spi_menu(bool menu) {
  xSemaphoreTake(sem, 0xffffffffUL);      // not in the middle of a sector
  if(!spi_by_hand) {
    mcu_hw_spi_data_hz = menu ? MENU_SPI_HZ : MCU_HW_SPI_HZ;
    mcu_hw_spi_read_gap = menu ? MENU_READ_GAP : 0;
  }
#ifdef MCU_HW_SPI_BULK
  if(!menu) menu_epoch = 0;
  else if(!menu_epoch) menu_epoch = ++menu_loads;
#endif
  xSemaphoreGive(sem);
}

void mcu_hw_spi_data(int on) {
  if(mcu_hw_spi_data_hz != MCU_HW_SPI_HZ)
    spi_set_baudrate(SPI_BUS, on ? mcu_hw_spi_data_hz : MCU_HW_SPI_HZ);
}

#ifdef MCU_HW_SPI_BULK
unsigned mcu_hw_spi_menu_epoch(void) { return menu_epoch; }

// ---- a sector's bytes by DMA, while other tasks run -------------------------
static int dma_tx = -1, dma_rx = -1;
static SemaphoreHandle_t dma_done, sleep_done;
unsigned mcu_hw_spi_dma_late;           // transfers that did not finish
// off until asked for (see fast_set()), so that nothing here can stop the
// machine from starting
volatile bool mcu_hw_dma_wanted;

static void dma_irq(void) {
  if(dma_rx >= 0 && dma_channel_get_irq1_status((uint)dma_rx)) {
    BaseType_t woken = pdFALSE;
    dma_channel_acknowledge_irq1((uint)dma_rx);
    xSemaphoreGiveFromISR(dma_done, &woken);
    portYIELD_FROM_ISR(woken);
  }
}

// A free channel from the top. Never from the bottom: the USB host takes its
// channel by number (0) when it starts and stops the machine if that is taken,
// which is what builds 17 and 18 of 2026-11-29 did.
static int spi_dma_channel(void) {
  for(int c = NUM_DMA_CHANNELS - 1; c > PIO_USB_DMA_TX_DEFAULT; c--)
    if(!dma_channel_is_claimed((uint)c)) {
      dma_channel_claim((uint)c);
      return c;
    }
  return -1;
}

// At the first sector that wants it, long after everything that claims DMA
// channels at start-up has done so. Only whoever holds the SPI bus comes here.
// Without a channel, a timer or a semaphore the bytes go as without DMA.
static bool spi_dma_usable(void) {
  static bool tried;
  if(!mcu_hw_dma_wanted || xTaskGetSchedulerState() != taskSCHEDULER_RUNNING) return false;
  if(!tried) {
    tried = true;
    dma_done = xSemaphoreCreateBinary();
    dma_tx = spi_dma_channel();
    int rx = spi_dma_channel();
    // the interrupt to itself: shared handlers are few, and asking for one too
    // many stops the machine
    if(dma_done && dma_tx >= 0 && rx >= 0 &&
       !irq_get_exclusive_handler(DMA_IRQ_1) && !irq_has_shared_handler(DMA_IRQ_1)) {
      dma_rx = rx;
      dma_channel_set_irq1_enabled((uint)rx, true);
      irq_set_exclusive_handler(DMA_IRQ_1, dma_irq);
      irq_set_enabled(DMA_IRQ_1, true);
    }
  }
  return dma_rx >= 0;
}

// "n" bytes out of "from", what comes back dropped. Sending only, on channels
// that only ever follow the SPI's own request lines. Reading by DMA is
// spi_read_chain(), further down: paced by a timer it sent bytes bunched and read
// them wrong, which damaged a card on 29 November 2026.
static bool spi_dma(const uint8_t *from, int n) {
  static uint8_t sink;
  spi_hw_t *hw = spi_get_hw(SPI_BUS);
  while(spi_is_busy(SPI_BUS)) tight_loop_contents();
  while(spi_is_readable(SPI_BUS)) (void)hw->dr;
  hw->icr = SPI_SSPICR_RORIC_BITS;
  xSemaphoreTake(dma_done, 0);

  dma_channel_config rx = dma_channel_get_default_config((uint)dma_rx);
  channel_config_set_transfer_data_size(&rx, DMA_SIZE_8);
  channel_config_set_read_increment(&rx, false);
  channel_config_set_write_increment(&rx, false);
  channel_config_set_dreq(&rx, spi_get_dreq(SPI_BUS, false));
  dma_channel_configure((uint)dma_rx, &rx, &sink, &hw->dr, (uint)n, false);

  dma_channel_config tx = dma_channel_get_default_config((uint)dma_tx);
  channel_config_set_transfer_data_size(&tx, DMA_SIZE_8);
  channel_config_set_read_increment(&tx, true);
  channel_config_set_write_increment(&tx, false);
  channel_config_set_dreq(&tx, spi_get_dreq(SPI_BUS, true));
  dma_channel_configure((uint)dma_tx, &tx, &hw->dr, from, (uint)n, false);

  dma_start_channel_mask((1u << dma_rx) | (1u << dma_tx));
  if(xSemaphoreTake(dma_done, pdMS_TO_TICKS(100)) == pdTRUE) return true;
  // an abort may raise the interrupt as if it had finished: off meanwhile
  dma_channel_set_irq1_enabled((uint)dma_rx, false);
  dma_channel_abort((uint)dma_tx);
  dma_channel_abort((uint)dma_rx);
  dma_channel_acknowledge_irq1((uint)dma_rx);
  dma_channel_set_irq1_enabled((uint)dma_rx, true);
  // nothing left behind: a byte still waiting would be taken as the answer to
  // the next one sent, and every answer from then on would be one late
  while(spi_is_busy(SPI_BUS)) tight_loop_contents();
  while(spi_is_readable(SPI_BUS)) (void)hw->dr;
  hw->icr = SPI_SSPICR_RORIC_BITS;
  mcu_hw_spi_dma_late++;
  return false;
}

static int64_t sleep_over(alarm_id_t id, void *context) {
  (void)id; (void)context;
  BaseType_t woken = pdFALSE;
  xSemaphoreGiveFromISR(sleep_done, &woken);
  portYIELD_FROM_ISR(woken);
  return 0;
}

// one sleeper at a time: whoever holds the card's lock
void mcu_hw_sleep_us(uint32_t us) {
  bool running = xTaskGetSchedulerState() == taskSCHEDULER_RUNNING;
  if(running && !sleep_done) sleep_done = xSemaphoreCreateBinary();
  if(!running || !sleep_done) {
    busy_wait_us_32(us);
    return;
  }
  xSemaphoreTake(sleep_done, 0);
  // 0: the time has passed already, and nothing was set
  alarm_id_t id = add_alarm_in_us(us, sleep_over, NULL, false);
  if(id < 0) { vTaskDelay(1); return; }
  if(id > 0 && xSemaphoreTake(sleep_done, pdMS_TO_TICKS(us / 1000 + 5)) != pdTRUE)
    cancel_alarm(id);
}
#endif

// a sector's bytes from the FPGA, with the pause it needs to set up each answer
// channel copied words to nowhere between a byte's arrival and the next one's start
#define DMA_READ_PAUSE 24u
static int chain[4] = { -1, -1, -1, -1 };
static bool spi_chain_ready(void) {
  for(int i = 0; i < 4; i++)
    if(chain[i] < 0 && (chain[i] = spi_dma_channel()) < 0) return false;
  return true;
}

// Reading by DMA, no timer: A byte is sent only when the one before it has arrived and a
// channel has then copied "gap" words to nowhere, so no two can ever be closer
// than that, however late the DMA is. The receiver chains to the pause, the pause
// to a channel that starts the sender from a list, the sender back to the
// receiver; the list ends in a zero, which starts nothing.
static bool spi_read_chain(uint8_t *into, int n, uint gap) {
  static uint8_t zero;
  static uint32_t from_word, to_word;
  static const uint8_t *list[512];
  spi_hw_t *hw = spi_get_hw(SPI_BUS);
  uint rx = (uint)chain[0], pause = (uint)chain[1], next = (uint)chain[2], tx = (uint)chain[3];
  while(spi_is_busy(SPI_BUS)) tight_loop_contents();
  while(spi_is_readable(SPI_BUS)) (void)hw->dr;
  hw->icr = SPI_SSPICR_RORIC_BITS;
  for(int i = 0; i < n - 1; i++) list[i] = &zero;
  list[n - 1] = NULL;

  dma_channel_config c = dma_channel_get_default_config(tx);
  channel_config_set_transfer_data_size(&c, DMA_SIZE_8);
  channel_config_set_read_increment(&c, false);
  channel_config_set_write_increment(&c, false);
  channel_config_set_chain_to(&c, rx);
  dma_channel_configure(tx, &c, &hw->dr, &zero, 1, false);

  c = dma_channel_get_default_config(next);
  channel_config_set_transfer_data_size(&c, DMA_SIZE_32);
  channel_config_set_read_increment(&c, true);
  channel_config_set_write_increment(&c, false);
  dma_channel_configure(next, &c, &dma_hw->ch[tx].al3_read_addr_trig, list, 1, false);

  c = dma_channel_get_default_config(pause);
  channel_config_set_transfer_data_size(&c, DMA_SIZE_32);
  channel_config_set_read_increment(&c, false);
  channel_config_set_write_increment(&c, false);
  channel_config_set_chain_to(&c, next);
  dma_channel_configure(pause, &c, &to_word, &from_word, gap, false);

  c = dma_channel_get_default_config(rx);
  channel_config_set_transfer_data_size(&c, DMA_SIZE_8);
  channel_config_set_read_increment(&c, false);
  channel_config_set_write_increment(&c, true);
  channel_config_set_dreq(&c, spi_get_dreq(SPI_BUS, false));
  channel_config_set_chain_to(&c, pause);
  dma_debug_hw->ch[rx].dbg_ctdreq = 0;
  dma_channel_configure(rx, &c, into, &hw->dr, 1, false);

  uint32_t began = time_us_32();
  dma_channel_start(rx);
  hw->dr = 0;                           // the first byte
  while((dma_hw->ch[rx].write_addr != (uintptr_t)(into + n) ||
         dma_hw->ch[next].read_addr != (uintptr_t)(list + n) || dma_channel_is_busy(next)) &&
        time_us_32() - began < 5000)
    tight_loop_contents();
  bool done = dma_hw->ch[rx].write_addr == (uintptr_t)(into + n) &&
              dma_hw->ch[next].read_addr == (uintptr_t)(list + n);
  uint all[4] = { rx, pause, next, tx };
  for(int i = 0; i < 4; i++) hw_clear_bits(&dma_hw->ch[all[i]].al1_ctrl, DMA_CH0_CTRL_TRIG_EN_BITS);
  for(int i = 0; i < 4; i++) dma_channel_abort(all[i]);
  while(spi_is_busy(SPI_BUS)) tight_loop_contents();
  while(spi_is_readable(SPI_BUS)) (void)hw->dr;
  hw->icr = SPI_SSPICR_RORIC_BITS;
  return done;
}

bool mcu_hw_spi_read(uint8_t *into, int n) {
#ifdef ENABLE_CORE_SWITCH
  if(!spi_selected) { memset(into, 0, (size_t)n); return false; }
#endif
  uint32_t gap = mcu_hw_spi_read_gap;
  if(!gap) {
    for(int i = 0; i < n; i++) into[i] = mcu_hw_spi_tx_u08(0);
    return true;
  }
#ifdef MCU_HW_SPI_BULK
  if(n <= 512 && spi_dma_usable() && spi_chain_ready()) {
    if(spi_read_chain(into, n, DMA_READ_PAUSE)) return true;
    mcu_hw_spi_dma_late++;
    return false;
  }
#endif
  spi_hw_t *hw = spi_get_hw(SPI_BUS);
  while(spi_is_readable(SPI_BUS)) (void)hw->dr;
  for(int i = 0; i < n; i++) {
    hw->dr = 0;
    while(!spi_is_readable(SPI_BUS)) tight_loop_contents();
    into[i] = (uint8_t)hw->dr;
    busy_wait_at_least_cycles(gap);
  }
  return true;
}

// Bytes whose answers are not wanted, back to back. Towards the FPGA only: it
// takes a byte every eight clocks (mcu_spi.v), but an answer is set up after the
// byte before it has arrived, so reading needs the pause between single calls.
bool mcu_hw_spi_write(const uint8_t *from, int n) {
#ifdef ENABLE_CORE_SWITCH
  if(!spi_selected) return false;
#endif
#ifdef MCU_HW_SPI_BULK
  // the menu core only: elsewhere as it has been tried
  if(n >= 64 && mcu_hw_spi_data_hz != MCU_HW_SPI_HZ && spi_dma_usable())
    return spi_dma(from, n);
#endif
  spi_write_blocking(SPI_BUS, from, (size_t)n);
  return true;
}

/* ======================================================================= */
/* ======                   custom usb host drivers              ========= */
/* ======================================================================= */

#include "xinput_host.h"
#include "asix_host.h"
#ifdef USE_USB_JTAG
#include "ftdi_host.h"
#endif

usbh_class_driver_t const* usbh_app_driver_get_cb(uint8_t* driver_count){
#ifdef USE_USB_JTAG
  static usbh_class_driver_t drivers[3];

  *driver_count = 3;
  memcpy(drivers+0, &usbh_xinput_driver, sizeof(usbh_class_driver_t));
  memcpy(drivers+1, &usbh_asix_driver, sizeof(usbh_class_driver_t));
  memcpy(drivers+2, &usbh_ftdi_driver, sizeof(usbh_class_driver_t));
#else
  static usbh_class_driver_t drivers[2];

  *driver_count = 2;
  memcpy(drivers+0, &usbh_xinput_driver, sizeof(usbh_class_driver_t));
  memcpy(drivers+1, &usbh_asix_driver, sizeof(usbh_class_driver_t));
#endif

  return drivers;
}

// the network connection state
#define NETWORK_STATUS_UNINITIALIZED        (0)
#define NETWORK_STATUS_TCPIP_INIT         (1<<0) // lwip has been initialized
#define NETWORK_STATUS_WIFI               (1<<1) // current setup is wifi based
#define NETWORK_STATUS_UP                 (1<<2) // wifi connected or ethernet up
#define NETWORK_STATUS_HAS_ADDR           (1<<3) // IP address is valid
#define NETWORK_STATUS_SNTP_STARTED       (1<<4) // sntp app is running
#define NETWORK_STATUS_TCP_CONNECTED      (1<<5) // the at wifi tcp connection is established
#define NETWORK_STATUS_WIFI_AUTO          (1<<6) // wifi started from config file (no serial at-wifi IO)

static uint8_t network_status = NETWORK_STATUS_UNINITIALIZED;

static char wifi_name[33];      // of the network last joined

const char *mcu_hw_wifi_name(void) {
  return wifi_name;
}

#define BOOT_NOTES 40
static struct { uint32_t ms; char text[44]; } boot_notes[BOOT_NOTES];
static unsigned boot_noted;

void boot_note(const char *format, ...) {
  if(boot_noted >= BOOT_NOTES) return;
  char text[sizeof(boot_notes[0].text)];
  va_list args;
  va_start(args, format);
  vsnprintf(text, sizeof(text), format, args);
  va_end(args);
  uint32_t ms = to_ms_since_boot(get_absolute_time());
  taskENTER_CRITICAL();
  if(boot_noted < BOOT_NOTES) {
    boot_notes[boot_noted].ms = ms;
    memcpy(boot_notes[boot_noted].text, text, sizeof(text));
    boot_noted++;
  }
  taskEXIT_CRITICAL();
}

bool mcu_hw_network_up(void) {
  return network_status != NETWORK_STATUS_UNINITIALIZED &&
         (network_status & NETWORK_STATUS_HAS_ADDR);
}
static bool asix_unmount_in_progress = false;

/* ======================================================================= */
/* ======                   ASIX ethernet                        ========= */
/* ======================================================================= */

#if CFG_TUH_CDC 
#define ENABLE_PPP
#endif

// LWIP network interface
#include "lwip/etharp.h"
#include "lwip/netif.h"
#include "lwip/dhcp.h"
#include "lwip/apps/sntp.h"

static err_t netif_asix_output(struct netif *netif, struct pbuf *p) {
  if(network_status == NETWORK_STATUS_UNINITIALIZED) return ERR_OK;
  
  tuh_asix_transmit(netif, p->payload, p->tot_len);
  return ERR_OK;
}

static err_t netif_asix_low_init(struct netif *netif) {
  netif->linkoutput = netif_asix_output;
  netif->output     = etharp_output;
  netif->mtu        = 1500; 
  netif->flags      = NETIF_FLAG_BROADCAST | NETIF_FLAG_ETHARP | NETIF_FLAG_ETHERNET | NETIF_FLAG_IGMP | NETIF_FLAG_MLD6;

  return ERR_OK;
}

static void netif_link_callback(struct netif *netif) {
  usb_debugf("netif link status changed %s", netif_is_link_up(netif) ? "up" : "down");
  if(netif_is_link_up(netif)) {
    network_status |= NETWORK_STATUS_UP;

    // If status callback was missed/raced, still surface IP once link is up.
    if(!ip4_addr_isany_val(*netif_ip4_addr(netif))) {
      if(!(network_status & NETWORK_STATUS_HAS_ADDR)) {
        usb_debugf("ASIX: link up with existing ip address");
        menu_notify_ip(ip4addr_ntoa(netif_ip4_addr(netif)));
      }
      network_status |= NETWORK_STATUS_HAS_ADDR;
    }
  } else {
    network_status &= ~NETWORK_STATUS_UP;
    network_status &= ~NETWORK_STATUS_HAS_ADDR;
    if(!asix_unmount_in_progress)
      menu_notify_network_disconnected();
  }
}

static void ntp_setup(struct netif *netif) {  
  if(!(network_status & NETWORK_STATUS_SNTP_STARTED)) {
    sntp_init();
    network_status |= NETWORK_STATUS_SNTP_STARTED;
  }
	
  // set ntp server from config if specified there
  if(inifile_config_has("ntp", "ip")) {
    for(int i=0;i<inifile_config_num_values("ntp", "ip");i++) {
      ip_addr_t sa;
      ip_addr_set_ip4_u32(&sa, htonl(inifile_config_get_ip_n("ntp", "ip", 0, i)));
      sntp_setserver(i, &sa);
    }
  }

  // only request ntp server via dhcp if it has not been set explicitely
  // and if the interface is ppp as that cannot use dhcp
  if(!netif || netif->name[0] != 'p' || netif->name[1] != 'p') 
    sntp_servermode_dhcp(!inifile_config_has("ntp", "ip"));
}

// this is actually called by axis _and_ the wifi
static void netif_status_callback(struct netif *netif) {
  usb_debugf("netif status changed %s", ip4addr_ntoa(netif_ip4_addr(netif)));

  // check if we got a valid IP (not ANY, which is 0.0.0.0)
  if(!ip4_addr_isany_val(*netif_ip4_addr(netif))) {
    if(!(network_status & NETWORK_STATUS_HAS_ADDR)) {
      // just got an ip address, start services
      usb_debugf("just got an ip address");
      boot_note("network address %s", ip4addr_ntoa(netif_ip4_addr(netif)));
      menu_notify_ip(ip4addr_ntoa(netif_ip4_addr(netif)));

      // display what sntp server is actually set (via DHCP)
      usb_debugf("SNTP server 0 is %s", ip4addr_ntoa(sntp_getserver(0)));
      ntp_setup(NULL);  // re-setup as dhcp may have been overwritten the ntp address
    }
    
    network_status |=  NETWORK_STATUS_HAS_ADDR;
  } else {
    network_status &= ~NETWORK_STATUS_HAS_ADDR;
    if(!asix_unmount_in_progress)
      menu_notify_network_disconnected();
  }
}
  
// re-use parts of the existing PICO/WIFI integration
#include "pico/async_context_freertos.h"
#include "pico/lwip_freertos.h"
#include "pico/cyw43_arch.h"

/* Number of seconds between 1970 and Feb 7, 2036 06:28:16 UTC (epoch 1) */
#define DIFF_SEC_1970_2036          ((u32_t)2085978496L)

void sntp_set_system_time(u32_t sec) {
  static bool noted;
  if(!noted) { noted = true; boot_note("time from a time server"); }
  debugf("%s(%lu)", __FUNCTION__, sec);

  time_t ut = sec + 3600 * inifile_config_get_int("ntp", "timezone", 0);
  struct tm* timeinfo = gmtime(&ut);

  // time is UTC ...
  debugf(" YEAR:     %u", 1900 + timeinfo->tm_year);
  debugf(" MONTH:    %u", 1 + timeinfo->tm_mon);
  debugf(" DAY:      %u", timeinfo->tm_mday);
  debugf(" WEEK DAY: %u", timeinfo->tm_wday);
  debugf(" HOUR:     %u", timeinfo->tm_hour);
  debugf(" MINUTE:   %u", timeinfo->tm_min);
  debugf(" SECOND:   %u", timeinfo->tm_sec);
  debugf(" DST:      %s", timeinfo->tm_isdst?"true":"false");

  // send time into core
  sys_set_time(SYS_TIME_FLAGS_NTP | ( timeinfo->tm_isdst?SYS_TIME_FLAGS_DST:0),
	       timeinfo->tm_year, timeinfo->tm_mon, timeinfo->tm_mday + (timeinfo->tm_wday << 5),
	       timeinfo->tm_hour, timeinfo->tm_min, timeinfo->tm_sec);
}

// set the name server of a static network config if config.ini names one
#include "lwip/dns.h"
static void netif_set_static_dns(void) {
  if(!inifile_config_has("network", "dns")) return;
  ip_addr_t dns;
  ip_addr_set_ip4_u32(&dns, htonl(inifile_config_get_ip("network", "dns", 0)));
  dns_setserver(0, &dns);
}

static void netif_up(struct netif *netif) {
  usb_debugf("netif_up(%c%c)", netif->name[0], netif->name[1]);
  
  // assign callbacks for link and status
  netif_set_link_callback(netif, netif_link_callback);
  netif_set_status_callback(netif, netif_status_callback);  

  // set the default interface and bring it up
  netif_set_default(netif);
  netif_set_up(netif);

  ntp_setup(netif);
    
  // don't start dhcp on the ppp interface
  if(netif->name[0] != 'p' || netif->name[1] != 'p')  {
    // Start DHCP client unless configured not to do so
    if(inifile_config_get_int("network", "mode", 1) == 1)    
      dhcp_start(netif);
    else {
      // set static network config. Default is 192.168.0.2/24 and gateway 192.168.0.1
      ip_addr_t ipaddr, netmask, gw;
      ip_addr_set_ip4_u32(&ipaddr, htonl(inifile_config_get_ip("network", "ip", 0xc0a80002)));
      ip_addr_set_ip4_u32(&netmask, htonl(inifile_config_get_ip("network", "mask", 0xffffff00)));
      ip_addr_set_ip4_u32(&gw, htonl(inifile_config_get_ip("network", "gw", 0xc0a80001)));
      netif_set_addr(netif, &ipaddr, &netmask, &gw);
      netif_set_static_dns();
    }
  } else
    usb_debugf("Not starting DHCP for PPP");
}

static void asix_net_register(asixh_interface_t *itf) {
  if(!(network_status & NETWORK_STATUS_TCPIP_INIT)) {
    usb_debugf("Ignoring USB network device since TCP stack is not initialized");
    return;
  }

  // if wifi has been connected, then no USB networking device will be accepted
  if((network_status & NETWORK_STATUS_UP) &&
     (network_status & NETWORK_STATUS_WIFI)) {
    usb_debugf("Ignoring USB network device since WIFI is connected");
    return;
  }

  // It is actually possible to register the usb network if wifi is
  // available but not connected. However, from this point on in this session, wifi is not
  // being used anymore, even if the usb network device is being unplugged.  
  network_status &= ~NETWORK_STATUS_WIFI;
  
  memcpy(itf->netif.hwaddr, itf->mac, ETH_HWADDR_LEN);
  itf->netif.hwaddr_len = ETH_HWADDR_LEN;
    
  // initialize the ASIX Ethernet network interface
  netif_add(&itf->netif, IP4_ADDR_ANY, IP4_ADDR_ANY, IP4_ADDR_ANY, NULL,
	    netif_asix_low_init, netif_input);
  
  itf->netif.name[0] = 'e';
  itf->netif.name[1] = '0';

  netif_up(&itf->netif);
}

void tuh_asix_mount_cb(asixh_interface_t *itf) {
  usb_debugf("%s(%d)", __FUNCTION__, itf->dev_addr);
  
  uint8_t xfer_result = tuh_descriptor_get_device_sync(itf->dev_addr, &desc.device, 18);
  if (XFER_RESULT_SUCCESS != xfer_result) {
    usb_debugf("Failed to get device descriptor");
    return;
  }
  
  usb_debugf("ID[%04x:%04x] ASIX Device", desc.device.idVendor, desc.device.idProduct);
  usb_debugf("Device Descriptor:");
  usb_debugf("  bLength             %u", desc.device.bLength);
  usb_debugf("  bDescriptorType     %u", desc.device.bDescriptorType);
  usb_debugf("  bcdUSB              %04x", desc.device.bcdUSB);
  usb_debugf("  bDeviceClass        %u", desc.device.bDeviceClass);
  usb_debugf("  bDeviceSubClass     %u", desc.device.bDeviceSubClass);
  usb_debugf("  bDeviceProtocol     %u", desc.device.bDeviceProtocol);
  usb_debugf("  bMaxPacketSize0     %u", desc.device.bMaxPacketSize0);
  usb_debugf("  idVendor            0x%04x", desc.device.idVendor);
  usb_debugf("  idProduct           0x%04x", desc.device.idProduct);
  usb_debugf("  bcdDevice           %04x", desc.device.bcdDevice);

  asix_net_register(itf);
}

// Invoked when device with asix device is un-mounted
void tuh_asix_umount_cb(asixh_interface_t *itf) {
  usb_debugf("[%u] ASIX Device is unmounted", itf->dev_addr);

  // ignore unmount if tcpip stack isn't even initialzed or
  // if wifi setup is active
  if(!(network_status & NETWORK_STATUS_TCPIP_INIT) ||
     (network_status & NETWORK_STATUS_WIFI)) {

    if(network_status & NETWORK_STATUS_WIFI)
      usb_debugf("Ignoring USB network device since WIFI interface has been detected");
    
    if(!(network_status & NETWORK_STATUS_TCPIP_INIT))
      usb_debugf("Ignoring USB network device since TCP stack is not initialized");

    return;
  }
  
  asix_unmount_in_progress = true;

  netif_set_down(&itf->netif);

  // unregister netif from stack
  netif_remove(&itf->netif);

  asix_unmount_in_progress = false;

  // On USB unplug, always show a network-down OSD message.
  menu_notify(MENU_EVENT_NETWORK_DISCONNECTED);
}

#ifdef ENABLE_PPP

#include "netif/ppp/ppp.h"
#include "netif/ppp/pppos.h"

// only one CDC device is supported, so only one PPP device can
// be detected
static ppp_pcb *ppp;
static struct netif ppp_netif;

static void ppp_status_cb(ppp_pcb *pcb, int err_code, void *ctx) {
  switch (err_code) {
  case PPPERR_NONE:
    usb_debugf("PPP Connected");
    break;
  case PPPERR_AUTHFAIL:
    usb_debugf("Authentication Failed");
    break;
  default:
    usb_debugf("PPP Error: %d", err_code);
  }
}

static int8_t cdc_idx = -1;
u32_t ppp_output_cb(ppp_pcb *pcb, const void *data, u32_t len, void *ctx) {
  // forward data to serial port
  if(cdc_idx < 0) {
    usb_debugf("CDC not available");
    return 0;
  }

  u32_t res = tuh_cdc_write(cdc_idx, data, len);
  if(res != len) usb_debugf("tuh_cdc_write(): unexpected result %d != %d", res, len);
  
  return res;
}

#endif

static void asix_net_task(__attribute__((unused)) void *parms) {
  // setup async context exactly like the cyw43 does it
  async_context_t *context = cyw43_arch_async_context();
  if (!context) {
    context = cyw43_arch_init_default_async_context();
    cyw43_arch_set_async_context(context);
  }

  lwip_freertos_init(context);
  network_status |= NETWORK_STATUS_TCPIP_INIT;

#ifdef ENABLE_PPP
  usb_debugf("Initializing PPP over serial");

  // initialize ppp to be used with the esp32_ppp dongle
  ppp = pppos_create(&ppp_netif, ppp_output_cb, ppp_status_cb, NULL);
#endif
 
  vTaskDelete(NULL);
}  

/* ======================================================================= */
/* ======                   XBOX controllers                     ========= */
/* ======================================================================= */

void tuh_xinput_report_received_cb(uint8_t dev_addr, uint8_t instance, xinputh_interface_t const* xid_itf, __attribute__((unused)) uint16_t len) {
  const xinput_gamepad_t *p = &xid_itf->pad;

  if (xid_itf->last_xfer_result == XFER_RESULT_SUCCESS) {
    if (xid_itf->connected && xid_itf->new_pad_data && sw_enter()) {

      // find matching hid report
      for(int idx=0;idx<MAX_XBOX_DEVICES;idx++) {
	if(xbox_state[idx].dev_addr == dev_addr && xbox_state[idx].instance == instance) {
	  
	  // build new state
	  unsigned char state =
	    ((p->wButtons & XINPUT_GAMEPAD_DPAD_UP   )?0x08:0x00) |
	    ((p->wButtons & XINPUT_GAMEPAD_DPAD_DOWN )?0x04:0x00) |
	    ((p->wButtons & XINPUT_GAMEPAD_DPAD_LEFT )?0x02:0x00) |
	    ((p->wButtons & XINPUT_GAMEPAD_DPAD_RIGHT)?0x01:0x00) |
	    ((p->wButtons & 0xf000) >> 8);
	  
	  // build extra button new state
	  unsigned char state_btn_extra =
	    ((p->wButtons & XINPUT_GAMEPAD_LEFT_SHOULDER  )?0x01:0x00) |
	    ((p->wButtons & XINPUT_GAMEPAD_RIGHT_SHOULDER )?0x02:0x00) |
	    ((p->wButtons & XINPUT_GAMEPAD_BACK           )?0x04:0x00) |
	    ((p->wButtons & XINPUT_GAMEPAD_START          )?0x08:0x00) |
      ((p->wButtons & XINPUT_GAMEPAD_LEFT_THUMB     )?0x40:0x00) |
      ((p->wButtons & XINPUT_GAMEPAD_RIGHT_THUMB    )?0x80:0x00);
	  
	  // build analog stick x,y state
	  int16_t sThumbLX = p->sThumbLX;
	  int16_t sThumbLY = p->sThumbLY;
	  uint8_t ax = byteScaleAnalog(sThumbLX);
	  uint8_t ay = ~byteScaleAnalog(sThumbLY);
	  
	  // map analog stick directions to digital
	  if(ax > (uint8_t) 0xc0) state |= 0x01;
	  if(ax < (uint8_t) 0x40) state |= 0x02;
	  if(ay > (uint8_t) 0xc0) state |= 0x04;
	  if(ay < (uint8_t) 0x40) state |= 0x08;
	  
	  // submit if state has changed
	  if((state != xbox_state[idx].state) ||
	     (state_btn_extra != xbox_state[idx].state_btn_extra) ||
	     (ax != xbox_state[idx].state_x) ||
	     (ay != xbox_state[idx].state_y)) {
	    
	    xbox_state[idx].state = state;
	    xbox_state[idx].state_btn_extra = state_btn_extra;
	    xbox_state[idx].state_x = ax;
	    xbox_state[idx].state_y = ay;

	    // usb_debugf("XBOX Joy%d: B %02x EB %02x X %02x Y %02x", xbox_state[idx].js_index, state, state_btn_extra, ax, ay);
	    hid_loader_button(xbox_state[idx].js_index, (state_btn_extra & 0x04) != 0);

	    if(osd_is_visible()) {
	      // if OSD is visible, then process events locally
	      menu_joystick_state(state);
	    } else if(xbox_state[idx].js_index != HID_JOYSTICK_NONE) {
	      // js_index can be HID_JOYSTICK_NONE if hid_allocate_joystick()
	      // ran out of free slots when this controller mounted - don't
	      // send an out-of-range device index to the core over SPI
	      mcu_hw_spi_begin();
	      mcu_hw_spi_tx_u08(SPI_TARGET_HID);
	      mcu_hw_spi_tx_u08(SPI_HID_JOYSTICK);
	      mcu_hw_spi_tx_u08(xbox_state[idx].js_index);
	      mcu_hw_spi_tx_u08(state);
	      mcu_hw_spi_tx_u08(ax); // gamepad analog X
	      mcu_hw_spi_tx_u08(ay); // gamepad analog Y
	      mcu_hw_spi_tx_u08(state_btn_extra); // gamepad extra buttons
	      mcu_hw_spi_end();
	    }
	  }
	}
      }
      sw_leave();
    }
    tuh_xinput_receive_report(dev_addr, instance);
  }
}

void tuh_xinput_mount_cb(uint8_t dev_addr, uint8_t instance, const xinputh_interface_t *xinput_itf) {
  const UsbGamepadMap *map;

  usb_debugf("xbox mounted %d/%d", dev_addr, instance);

  // search for a free xbox entry
  int idx;
  for(idx=0;idx<MAX_XBOX_DEVICES && (xbox_state[idx].dev_addr != 0xff);idx++);
  if(idx != MAX_XBOX_DEVICES) {
    usb_debugf("Using XBOX entry %d", idx);
    xbox_state[idx].dev_addr = dev_addr;
    xbox_state[idx].instance = instance;
    xbox_state[idx].state = 0;
    xbox_state[idx].state_btn_extra = 0;
    xbox_state[idx].state_x = 0;
    xbox_state[idx].state_y = 0;
    xbox_state[idx].js_index = hid_allocate_joystick();

    tusb_desc_device_t device;
    if(tuh_descriptor_get_device_local(dev_addr, &device))  {
      // lookup for VID/PID/Version
      map = find_usb_gamepad_map(device.idVendor, device.idProduct, device.bcdDevice);
    
      if (map) {
	usb_debugf("Found gamepad map: %s (VID=%04x PID=%04x VER=%04x)",
		   map->name, map->vid, map->pid, map->version);

	show_map(map);
      
	xbox_state[idx].map = map;
	xbox_state[idx].map_found = 1;
	xbox_state[idx].map_checked = 1;
      } else {
	usb_debugf("No map for VID=%04x PID=%04x, VERSION=%04x",
		   device.idVendor, device.idProduct, device.bcdDevice);
	xbox_state[idx].map = NULL;
	xbox_state[idx].map_found = 0;
	xbox_state[idx].map_checked = 1;
      }    
    }
  } else
    usb_debugf("Error, no more free XBOX entries");

  // If this is a Xbox 360 Wireless controller we need to wait for a connection packet
  // on the in pipe before setting LEDs etc. So just start getting data until a controller is connected.
  if (xinput_itf->type == XBOX360_WIRELESS && xinput_itf->connected == false) {
    tuh_xinput_receive_report(dev_addr, instance);
    return;
  }
  tuh_xinput_set_led(dev_addr, instance, 0, true);
  tuh_xinput_set_led(dev_addr, instance, 1, true);
  tuh_xinput_set_rumble(dev_addr, instance, 0, 0, true);
  tuh_xinput_receive_report(dev_addr, instance);

  usb_check_devices();
}

void tuh_xinput_umount_cb(uint8_t dev_addr, uint8_t instance) {
  usb_debugf("xbox unmounted %d/%d", dev_addr, instance);

  // find matching hid report
  for(int idx=0;idx<MAX_XBOX_DEVICES;idx++) {
    if(xbox_state[idx].dev_addr == dev_addr && xbox_state[idx].instance == instance) {
      usb_debugf("releasing %d/%d", idx, xbox_state[idx].js_index);
      xbox_state[idx].dev_addr = 0xff;
      hid_release_joystick(xbox_state[idx].js_index);
    }
  }
  usb_check_devices();
}

#if CFG_TUH_CDC 
// Invoked when received new data
void tuh_cdc_rx_cb(uint8_t idx) {
  static uint8_t buf[128];

  // forward cdc interfaces -> console
  uint32_t count = tuh_cdc_read(idx, buf, sizeof(buf));

  // Forward the data into lwip/ppp
  pppos_input(ppp, buf, count);
}

static void process_line_state_cb(tuh_xfer_t *xfer) {
  usb_debugf("process_line_state_cb(%d)", xfer->user_data);

  // on esp32: RTS -> EN (reset)
  //           DTR -> GPIO0  
  usb_debugf("DTR (GPIO0): %d", tuh_cdc_get_dtr(cdc_idx));
  usb_debugf("RTS (EN): %d", tuh_cdc_get_rts(cdc_idx));
    
  vTaskDelay(pdMS_TO_TICKS(10));
    
  // DTR = bit 0, RTS = bit 1
  if(xfer->user_data == 0)
    tuh_cdc_set_rts(cdc_idx, 0, process_line_state_cb, 0x1);
  if(xfer->user_data == 1)
    tuh_cdc_set_rts(cdc_idx, 1, process_line_state_cb, 0x2);
  if(xfer->user_data == 2) {  
    ppp_connect(ppp, 0); // `0` for no holdoff delay
    ppp_set_usepeerdns(ppp, 1);

    netif_up(&ppp_netif);
  }
}

void tuh_cdc_mount_cb(uint8_t idx) {
  cdc_idx = idx;
  tuh_itf_info_t itf_info = { 0 };
  tuh_cdc_itf_get_info(idx, &itf_info);

  usb_debugf("CDC%d Interface is mounted: address = %u, itf_num = %u",
	     idx, itf_info.daddr, itf_info.desc.bInterfaceNumber);

  cdc_line_coding_t line_coding = { 0 };
  if (tuh_cdc_get_local_line_coding(idx, &line_coding)) {
    usb_debugf("  Baudrate: %" PRIu32 ", Stop Bits : %u",
	       line_coding.bit_rate, line_coding.stop_bits);
    usb_debugf("  Parity  : %u, Data Width: %u",
	       line_coding.parity, line_coding.data_bits);
  }

  // trigger first transfer
  tuh_xfer_t xfer =  {.user_data=0 };
  process_line_state_cb(&xfer);
}

void tuh_cdc_umount_cb(uint8_t idx) {
  tuh_itf_info_t itf_info = { 0 };
  tuh_cdc_itf_get_info(idx, &itf_info);

  usb_debugf("CDC Interface is unmounted: address = %u, itf_num = %u",
	     itf_info.daddr, itf_info.desc.bInterfaceNumber);

  cdc_idx = -1;
}
#endif


#include "hardware/watchdog.h"
#include "pico/bootrom.h"

// Dev convenience for the OSD "Reboot to BOOTSEL" entry (see menu.c) -
// drops straight into the UF2 mass-storage bootloader without a
// physical BOOTSEL button press, so flashing a new build during
// iterative testing doesn't require unplugging/replugging the board.
void mcu_hw_reboot_bootsel(void) {
  trial_cancel();
  reset_usb_boot(0, 0);
}

#include "http_client.h"
#include "../download.h"
#include "../unpack.h"
#ifdef MCU_HW_SPI_BULK
#include "queue.h"
#include "../sdc_bulk.h"
#endif

// see the matching declaration/comment in mcu_hw.h - these just wrap
// http_client.h's calls behind an opaque void* so gowin.c can stay
// platform-agnostic. ctx is malloc'd here and freed in the matching
// close call; there's no pool/limit since only one core upload (of
// any kind - USB, SD, or HTTP) ever runs at a time.
bool mcu_hw_http_get_open(const char *url, void **ctx_out, uint32_t *size_out) {
  http_get_ctx_t *ctx = pvPortMalloc(sizeof(http_get_ctx_t));
  if(!ctx) return false;

  if(!http_get_open(url, ctx, size_out)) {
    vPortFree(ctx);
    return false;
  }

  *ctx_out = ctx;
  return true;
}

int mcu_hw_http_get_read(void *ctx, uint8_t *buf, int maxlen) {
  return http_get_read((http_get_ctx_t*)ctx, buf, maxlen);
}

#ifdef ENABLE_CORE_STORE
void mcu_hw_http_login(const char *url, const char *user, const char *password) {
  http_set_login(url, user, password);
}
void mcu_hw_http_ca(const char *pem) {
  if(!http_set_extra_ca(pem)) debugf("http: the certificate on the card cannot be used");
}
const char *mcu_hw_http_error(void) {
  return http_last_error();
}
bool mcu_hw_http_clock(const char *url) {
  return http_clock_fetch(url);
}

const char *mcu_hw_http_get_modified(void *ctx) {
  return ((http_get_ctx_t*)ctx)->modified;
}

// ---- the staging slot in this chip's own flash ------------------------------
#include "pico/flash.h"
#include "pico/btstack_flash_bank.h"

_Static_assert(CS_SLOT_OFFSET + CS_SLOT_SIZE <= PICO_FLASH_BANK_STORAGE_OFFSET,
               "the core slot must end below the Bluetooth keys");
_Static_assert(CS_SECTOR == FLASH_SECTOR_SIZE && CS_PAGE == FLASH_PAGE_SIZE, "flash sizes");

typedef struct { uint32_t offset, length; const uint8_t *from; } flash_job_t;

// run with interrupts off: nothing may execute from flash meanwhile
static void flash_erase_job(void *context) {
  flash_job_t *job = context;
  flash_range_erase(job->offset, job->length);
}
static void flash_program_job(void *context) {
  flash_job_t *job = context;
  flash_range_program(job->offset, job->from, job->length);
}

// the one place that writes this flash: never outside the slot
static bool in_slot(uint32_t offset, uint32_t length) {
  return offset >= CS_SLOT_OFFSET && length <= CS_SLOT_SIZE &&
         offset + length <= CS_SLOT_OFFSET + CS_SLOT_SIZE;
}

// Interrupts are off while the flash is written, and with them the USB frames:
// the devices drop into suspend or worse, and the link to the Tang with them.
static volatile bool flash_written;

static bool store_erase(void *ctx, uint32_t offset, uint32_t length) {
  (void)ctx;
  flash_written = true;
  flash_job_t job = { offset, length, NULL };
  return in_slot(offset, length) &&
         flash_safe_execute(flash_erase_job, &job, 1000) == PICO_OK;
}

static bool store_program(void *ctx, uint32_t offset, const uint8_t *from, uint32_t length) {
  (void)ctx;
  flash_job_t job = { offset, length, from };
  return in_slot(offset, length) &&
         flash_safe_execute(flash_program_job, &job, 1000) == PICO_OK;
}

static const uint8_t *store_flash(void *ctx, uint32_t offset) {
  (void)ctx;
  return (const uint8_t *)(XIP_BASE + offset);
}

bool mcu_hw_core_store_flash(cs_io_t *io) {
  extern char __flash_binary_end;
  if((uintptr_t)&__flash_binary_end > XIP_BASE + CS_SLOT_OFFSET) return false;
  io->erase = store_erase;
  io->program = store_program;
  io->flash = store_flash;
  return true;
}
#endif

void mcu_hw_http_get_close(void *ctx) {
  if(!ctx) return;
  http_get_close((http_get_ctx_t*)ctx);
  vPortFree(ctx);
}

// Writes the open HTTP body (size bytes already known from
// mcu_hw_http_get_open()) into the already-open FatFs file fp, a whole sector
// at a time (dl_copy(), download.h), each f_write() wrapped in
// sdc_lock()/unlock().
void (*mcu_hw_download_progress)(uint32_t done, uint32_t total);

struct pipe;
typedef struct { void *http; FIL *fp; FRESULT fr; dl_record_t *record; struct pipe *pipe; } download_t;

// the least task memory seen free while a download's bytes arrive
static void download_memory(dl_record_t *record) {
  uint32_t now = xPortGetFreeHeapSize();
  if(!record->free_least || now < record->free_least) record->free_least = now;
}

bool (*mcu_hw_download_cancel)(void);
void (*mcu_hw_download_taken)(int bytes);
bool mcu_hw_download_background;

static int download_read(void *context, uint8_t *into, int want) {
  if(mcu_hw_download_cancel && mcu_hw_download_cancel()) return -1;
  download_memory(((download_t *)context)->record);
  int n = mcu_hw_http_get_read(((download_t *)context)->http, into, want);
  if(n > 0 && mcu_hw_download_taken) mcu_hw_download_taken(n);
  return n;
}

// ---- writing the card while the next bytes arrive ---------------------------
// With the menu core (sdc_bulk.h) a sector's bytes go to the FPGA by DMA and
// the card does the rest, so a task of its own can write while the download goes
// on: large pieces, handed over in turn. Without the memory for it, or with
// another core, each piece is written as it comes, as before.
#define PIPE_CHUNK 8192u
#define PIPE_BUFFERS 3
#define PIPE_STACK_WORDS 2048
#define PIPE_SPARE (14u * 1024u)        // task memory left for everyone else
#define PIPE_FROM (64u * 1024u)         // smaller files are not worth a task

#ifdef MCU_HW_SPI_BULK
typedef struct { uint8_t *buffer; uint32_t bytes; } piece_t;
typedef struct pipe {
  QueueHandle_t full, empty;
  SemaphoreHandle_t gone;
  FIL *fp;
  volatile FRESULT fr;
  volatile bool failed;
  piece_t now;                  // being filled
  uint64_t card_us;
  uint32_t stack_least;
  uint8_t *buffers[PIPE_BUFFERS];
} pipe_t;

uint32_t mcu_hw_pipe_stack_least;       // words never used, for DLSTATS

static void pipe_task(void *parms) {
  pipe_t *p = parms;
  for(;;) {
    piece_t piece;
    xQueueReceive(p->full, &piece, portMAX_DELAY);
    if(!piece.bytes) break;
    if(!p->failed) {
      UINT written = 0;
      uint64_t t0 = time_us_64();
      sdc_lock();
      FRESULT fr = f_write(p->fp, piece.buffer, piece.bytes, &written);
      sdc_unlock();
      p->card_us += time_us_64() - t0;
      if(fr != FR_OK || written != piece.bytes) { p->fr = fr; p->failed = true; }
    }
    xQueueSend(p->empty, &piece, portMAX_DELAY);
  }
  p->stack_least = uxTaskGetStackHighWaterMark(NULL);
  xSemaphoreGive(p->gone);
  vTaskDelete(NULL);
}

static void pipe_release(pipe_t *p) {
  for(int i = 0; i < PIPE_BUFFERS; i++) if(p->buffers[i]) vPortFree(p->buffers[i]);
  if(p->full) vQueueDelete(p->full);
  if(p->empty) vQueueDelete(p->empty);
  if(p->gone) vSemaphoreDelete(p->gone);
  vPortFree(p);
}

static pipe_t *pipe_open(FIL *fp, uint32_t size) {
  if(size < PIPE_FROM || !sdc_bulk_usable() ||
     xPortGetFreeHeapSize() < PIPE_BUFFERS * PIPE_CHUNK + 4 * PIPE_STACK_WORDS + PIPE_SPARE)
    return NULL;
  pipe_t *p = pvPortMalloc(sizeof(pipe_t));
  if(!p) return NULL;
  memset(p, 0, sizeof(*p));
  p->fp = fp;
  p->full = xQueueCreate(PIPE_BUFFERS + 1, sizeof(piece_t));
  p->empty = xQueueCreate(PIPE_BUFFERS, sizeof(piece_t));
  p->gone = xSemaphoreCreateBinary();
  bool ok = p->full && p->empty && p->gone;
  for(int i = 0; ok && i < PIPE_BUFFERS; i++) {
    p->buffers[i] = pvPortMalloc(PIPE_CHUNK);
    ok = p->buffers[i] != NULL;
    if(ok) {
      piece_t piece = { p->buffers[i], 0 };
      xQueueSend(p->empty, &piece, 0);
    }
  }
  // above the downloading task, so that it goes on as soon as a sector's bytes
  // have left; it waits the rest of the time
  if(!ok || xTaskCreate(pipe_task, "card write", PIPE_STACK_WORDS, p,
                        uxTaskPriorityGet(NULL) + 1, NULL) != pdPASS) {
    pipe_release(p);
    return NULL;
  }
  return p;
}

static bool pipe_write(pipe_t *p, const uint8_t *from, uint32_t n) {
  while(n && !p->failed) {
    if(!p->now.buffer) {
      xQueueReceive(p->empty, &p->now, portMAX_DELAY);
      p->now.bytes = 0;
    }
    uint32_t room = PIPE_CHUNK - p->now.bytes, take = n < room ? n : room;
    memcpy(p->now.buffer + p->now.bytes, from, take);
    p->now.bytes += take;
    from += take;
    n -= take;
    if(p->now.bytes == PIPE_CHUNK) {
      xQueueSend(p->full, &p->now, portMAX_DELAY);
      p->now.buffer = NULL;
    }
  }
  return !p->failed;
}

// writes what is left and ends the task: true if everything is in the file
static bool pipe_close(download_t *d) {
  pipe_t *p = d->pipe;
  if(!p) return true;
  uint64_t t0 = time_us_64();
  if(p->now.buffer && p->now.bytes) xQueueSend(p->full, &p->now, portMAX_DELAY);
  piece_t end = { NULL, 0 };
  xQueueSend(p->full, &end, portMAX_DELAY);
  xSemaphoreTake(p->gone, portMAX_DELAY);
  bool ok = !p->failed;
  if(!ok) d->fr = p->fr;
  d->record->write_us += time_us_64() - t0;
  d->record->writer_us = p->card_us;
  mcu_hw_pipe_stack_least = p->stack_least;
  pipe_release(p);
  d->pipe = NULL;
  return ok;
}
#else
static bool pipe_close(download_t *d) { (void)d; return true; }
#endif

static bool download_write(void *context, const uint8_t *from, int n) {
  download_t *d = context;
#ifdef MCU_HW_SPI_BULK
  if(d->pipe) return pipe_write(d->pipe, from, (uint32_t)n);
#endif
  UINT written = 0;
  sdc_lock();
  d->fr = f_write(d->fp, from, (UINT)n, &written);
  sdc_unlock();
  return d->fr == FR_OK && written == (UINT)n;
}

static uint64_t download_now(void) { return time_us_64(); }

// the screen is told a few times a second: each time is a card write of its own
static void download_progress(uint32_t done, uint32_t total) {
  static uint64_t told;
  uint64_t now = time_us_64();
  if(done != total && now - told < 400000) return;
  told = now;
  if(mcu_hw_download_progress) mcu_hw_download_progress(done, total);
}

static http_download_result_t mcu_hw_http_write_body(void *http, FIL *fp, uint32_t size,
                                                     dl_record_t *record) {
  uint8_t buffer[512] __attribute__((aligned(4)));
  download_t d = { http, fp, FR_OK, record, NULL };
  const dl_io_t io = { download_read, download_write, download_now, download_progress };
#ifdef MCU_HW_SPI_BULK
  if(!mcu_hw_download_background) d.pipe = pipe_open(fp, size);
#endif
  dl_end_t end = dl_copy(&io, &d, size, buffer, (int)sizeof(buffer), record);
  if(!pipe_close(&d) && end == DL_OK) end = record->end = DL_WRITE_FAILED;
  if(end == DL_READ_FAILED) {
    usb_debugf("http download: read failed after %lu of %lu bytes", (unsigned long)record->bytes, (unsigned long)size);
    return HTTP_DL_ERR_HTTP_READ;
  }
  if(end == DL_WRITE_FAILED) {
    usb_debugf("http download: f_write failed after %lu bytes (%d)", (unsigned long)record->bytes, d.fr);
    return HTTP_DL_ERR_FILE_WRITE;
  }
  return HTTP_DL_OK;
}

// ---- Wi-Fi power saving off while a large file arrives ----------------------
// "DLPM 0" on the command port leaves power saving on, to compare, or should a
// Bluetooth pad suffer: the radio is shared. Until the next restart.
#define DOWNLOAD_AWAKE_FROM (256u * 1024u)
static bool download_awake_wanted = true;

#ifdef ENABLE_WIFI
static int download_awake;      // downloads that hold it off

static bool download_wifi_hold(uint32_t size) {
  if(!download_awake_wanted || size < DOWNLOAD_AWAKE_FROM ||
     !(network_status & NETWORK_STATUS_WIFI)) return false;
  taskENTER_CRITICAL();
  bool first = !download_awake++;
  taskEXIT_CRITICAL();
  if(first) cyw43_wifi_pm(&cyw43_state, CYW43_NONE_PM);
  return true;
}

static void download_wifi_release(bool held) {
  if(!held) return;
  taskENTER_CRITICAL();
  bool last = !--download_awake;
  taskEXIT_CRITICAL();
  if(last) cyw43_wifi_pm(&cyw43_state, CYW43_PERFORMANCE_PM);
}
#else
static bool download_wifi_hold(uint32_t size) { (void)size; return false; }
static void download_wifi_release(bool held) { (void)held; }
#endif

bool mcu_hw_wifi_hold(void) { return download_wifi_hold(DOWNLOAD_AWAKE_FROM); }
void mcu_hw_wifi_release(bool held) { download_wifi_release(held); }

// finishes a download's record, keeps it and says it on the log
static void download_done(dl_record_t *record, uint64_t started) {
  static char line[384];
  record->total_us = time_us_64() - started;
  if(record->end != DL_OK)
    snprintf(record->why, sizeof(record->why), "%s", http_last_error());
  dl_keep(record);
  if(dl_line(0, line, sizeof(line))) usb_debugf("download %s", line);
}

// ---- the file sent compressed (unpack.h) ------------------------------------
// "DLZ 0" on the command port never accepts gzip, to compare, or should it give
// trouble. Until the next restart.
static bool download_gzip_wanted = true;

typedef struct {
  download_t d;                 // first: download_read and download_write take it
  FIL fil;
  const char *local_path;
  bool awake;
  unsigned retries;
} copy_t;

// a HEAD of the file, or a GET that accepts gzip
static bool copy_ask(const char *url, bool head, void **http, uint32_t *size,
                     char date[UNPACK_DATE], bool *gzip) {
  http_get_ctx_t *ctx = pvPortMalloc(sizeof(http_get_ctx_t));
  if(!ctx) return false;
  if(!(head ? http_head_open(url, ctx, size) : http_get_gzip_open(url, ctx, size))) {
    vPortFree(ctx);
    return false;
  }
  snprintf(date, UNPACK_DATE, "%s", ctx->modified);
  if(gzip) *gzip = ctx->gzip;
  *http = ctx;
  return true;
}

static bool copy_head(void *context, const char *url, uint32_t *size, char date[UNPACK_DATE]) {
  (void)context;
  void *http = NULL;
  if(!copy_ask(url, true, &http, size, date, NULL)) return false;
  mcu_hw_http_get_close(http);
  return true;
}

bool mcu_hw_http_head(const char *url, uint32_t *size, char *date) {
  return copy_head(NULL, url, size, date);
}

static bool copy_open(void *context, const char *url, uint32_t *length, char date[UNPACK_DATE],
                      bool *gzip) {
  return copy_ask(url, false, &((copy_t *)context)->d.http, length, date, gzip);
}

static void copy_close(void *context) {
  copy_t *c = context;
  mcu_hw_http_get_close(c->d.http);
  c->d.http = NULL;
}

// as the file's own download makes it: contiguous when it can be
static bool copy_start(void *context, uint32_t size) {
  copy_t *c = context;
  sdc_lock();
  FRESULT fr = f_open(&c->fil, c->local_path, FA_CREATE_ALWAYS | FA_WRITE);
  sdc_unlock();
  if(fr != FR_OK) {
    usb_debugf("http download: f_open(%s) failed (%d)", c->local_path, fr);
    return false;
  }
  sdc_lock();
  FRESULT er = f_expand(&c->fil, size, 1);
  sdc_unlock();
  if(er != FR_OK)
    usb_debugf("http download: f_expand(%s, %lu) not contiguous (%d), writing incrementally",
               c->local_path, (unsigned long)size, er);
  c->awake = download_wifi_hold(size);
  c->d.record->wifi_awake = c->awake;
  c->retries = sdc_write_failures;
#ifdef MCU_HW_SPI_BULK
  c->d.pipe = pipe_open(&c->fil, size);
#endif
  return true;
}

static bool copy_finish(void *context, bool good) {
  copy_t *c = context;
  if(!pipe_close(&c->d)) good = false;
  sdc_lock();
  f_close(&c->fil);
  if(!good) f_unlink(c->local_path);
  sdc_unlock();
  download_wifi_release(c->awake);
  c->d.record->card_retries = sdc_write_failures - c->retries;
  return good;
}

static size_t copy_free_memory(void *context) { (void)context; return xPortGetFreeHeapSize(); }
static void *copy_alloc(size_t n) { return pvPortMalloc(n); }
static void copy_release(void *p) { vPortFree(p); }

static unpack_how_t download_gzip(const char *url, const char *local_path, dl_record_t *record) {
  static const unpack_env_t env = { copy_head, copy_open, copy_close, copy_start,
                                    copy_finish, copy_free_memory, copy_alloc, copy_release };
  const dl_io_t io = { download_read, download_write, download_now, download_progress };
  copy_t *c = pvPortMalloc(sizeof(copy_t));     // a FIL is too big for some stacks
  if(!c) { record->plain_why = "memory"; return UNPACK_PLAIN; }
  memset(c, 0, sizeof(*c));
  c->d.fp = &c->fil;
  c->d.record = record;
  c->local_path = local_path;
  unpack_how_t how = unpack_try(url, &env, &io, c, record);
  vPortFree(c);
  return how;
}

// See the declaration in mcu_hw.h for why this exists and (2026-11-24)
// for the contiguous/atomic behaviour added in Stage A of
// design notes.
http_download_result_t mcu_hw_http_download_to_file(const char *url, const char *local_path) {
  void *http = NULL;
  uint32_t size = 0;
  dl_record_t record = {0};
  const char *name = strrchr(local_path, '/');
  snprintf(record.name, sizeof(record.name), "%s", name ? name + 1 : local_path);
  uint64_t started = time_us_64();
  if(download_gzip_wanted && !mcu_hw_download_background) {
    unpack_how_t how = download_gzip(url, local_path, &record);
    if(how != UNPACK_PLAIN) {
      download_done(&record, started);
      if(how == UNPACK_DONE) {
        usb_debugf("http download: %s -> %s OK (%lu bytes, %lu of gzip)", url, local_path,
                   (unsigned long)record.bytes, (unsigned long)record.packed);
        return HTTP_DL_OK;
      }
      usb_debugf("http download: %s -> %s FAILED after %lu bytes (gzip accepted)", url,
                 local_path, (unsigned long)record.bytes);
      return record.end == DL_NO_FILE ? HTTP_DL_ERR_FILE_OPEN :
             record.end == DL_WRITE_FAILED ? HTTP_DL_ERR_FILE_WRITE : HTTP_DL_ERR_HTTP_READ;
    }
    // what asking for gzip cost stays in the record's total and "head"
    record.packed = 0;
    record.unpack_us = 0;
    record.end = DL_OK;
  } else record.plain_why = mcu_hw_download_background ? "background" : "switched off";
  uint64_t asked = time_us_64();
  if(!mcu_hw_http_get_open(url, &http, &size)) {
    usb_debugf("http download: open of %s failed", url);
    record.end = DL_NOT_OPENED;
    record.connect_us = time_us_64() - asked;
    download_done(&record, started);
    return HTTP_DL_ERR_HTTP_OPEN;
  }
  uint64_t opened = time_us_64();
  record.connect_us = opened - asked;
  record.size = size;

  // FatFS here has no locking of its own (FF_FS_REENTRANT/FF_FS_LOCK are
  // both 0 in ffconf.h), and the SD card itself is only reachable through
  // the FPGA's companion SPI bus - sdc_lock()/sdc_unlock() is what
  // actually serialises that bus against the core's own disk-relay task
  // (see sdc.c). Every FatFS call below is wrapped this way.

  // 2026-11-24, live hardware debugging session: the original Stage A
  // design here (write to a temp sibling, then f_rename() it into
  // place once the body is fully received, so a dropped connection or
  // an interrupted write can never damage a good existing file at
  // local_path) turned out to depend on f_rename() working reliably
  // against this card over the companion's FPGA/SPI relay. It doesn't:
  // a plain f_rename(tmp, local_path) on this hardware fails with
  // FatFs error 1 (FR_DISK_ERR), confirmed live and repeatedly,
  // regardless of whether local_path already exists or is mounted
  // (mcu_hw_path_is_mounted() was checked and is not the bug). Rather than ship
  // a "safety" mechanism that doesn't actually work on the real
  // target, this goes back to writing straight into local_path - the
  // exact behaviour this function had before Stage A - keeping only
  // the f_expand() contiguous pre-allocation, which doesn't need
  // f_rename() and has native-test and hardware evidence of working.
  // This does reopen the "truncated file on a dropped connection"
  // weakness Stage A set out to close: nothing removes the partial
  // file, and amiga_launcher_task() treats any existing
  // /sd/library/ file as a good cached copy. The removed temp-file
  // code is in commit 845c3a9 for whoever root-causes f_rename.
  sdc_lock();
  FIL fil;
  FRESULT fr = f_open(&fil, local_path, FA_CREATE_ALWAYS | FA_WRITE);
  sdc_unlock();
  if(fr != FR_OK) {
    usb_debugf("http download: f_open(%s) failed (%d)", local_path, fr);
    mcu_hw_http_get_close(http);
    record.end = DL_NO_FILE;
    record.prepare_us = time_us_64() - opened;
    download_done(&record, started);
    return HTTP_DL_ERR_FILE_OPEN;
  }

  // f_expand rejects size 0 outright (FR_DENIED, see ff.c), and a
  // zero-length body has nothing to pre-allocate anyway - skip it and
  // fall straight through to the ordinary write loop (which will just
  // write nothing, same as today for an empty response).
  if(size > 0) {
    sdc_lock();
    FRESULT er = f_expand(&fil, size, 1);
    sdc_unlock();
    if(er != FR_OK)
      usb_debugf("http download: f_expand(%s, %lu) not contiguous (%d), writing incrementally", local_path, (unsigned long)size, er);
  }

  record.prepare_us = time_us_64() - opened;
  record.wifi_awake = !mcu_hw_download_background && download_wifi_hold(size);
  unsigned retries = sdc_write_failures;
  http_download_result_t result = mcu_hw_http_write_body(http, &fil, size, &record);
  uint32_t total = record.bytes;

  sdc_lock();
  f_close(&fil);
  sdc_unlock();
  mcu_hw_http_get_close(http);
  download_wifi_release(record.wifi_awake);
  record.card_retries = sdc_write_failures - retries;
  download_done(&record, started);

  if(result == HTTP_DL_OK && total == size) {
    usb_debugf("http download: %s -> %s OK (%lu bytes, direct)", url, local_path, (unsigned long)total);
    return HTTP_DL_OK;
  }
  usb_debugf("http download: %s -> %s FAILED (%lu of %lu bytes, direct)", url, local_path,
             (unsigned long)total, (unsigned long)size);
  return result == HTTP_DL_OK ? HTTP_DL_ERR_HTTP_READ : result;
}


void mcu_hw_reset(void) {
  debugf("HW reset");
#ifdef ENABLE_WIFI
  // Leave the access point before the restart (core switch, reset from the menu), else it
  // still holds the association and drops the first authentication after the restart. The
  // short wait lets the chip send the disassociation.
  if((network_status & NETWORK_STATUS_WIFI) && (network_status & NETWORK_STATUS_UP)) {
    cyw43_wifi_leave(&cyw43_state, CYW43_ITF_STA);
    busy_wait_ms(50);
  }
#endif
  trial_cancel();
  watchdog_reboot(0, 0, 10);
  while(1);
}

/* ========================================================================= */
/* ======                              WiFi                           ====== */
/* ========================================================================= */

// how long mcu_hw_wifi_connect() waits for one network
#define WIFI_JOIN_TIMEOUT_MS 30000
static uint32_t wifi_join_timeout_ms = WIFI_JOIN_TIMEOUT_MS;

#ifdef DEBUG_WIFI_HEADER
#include DEBUG_WIFI_HEADER
#endif

#ifdef ENABLE_WIFI
// One join at a time: two at once, and one's success could be taken for the
// other's. While the user's own attempt waits or runs, any other gives way.
static SemaphoreHandle_t wifi_joining;
static volatile TaskHandle_t wifi_user_task;
#endif

#ifndef ENABLE_WIFI
void mcu_hw_wifi_scan(void) {
  at_wifi_puts("WiFi not available\r\n");
}
bool mcu_hw_wifi_connect(__attribute__((unused)) char *ssid, __attribute__((unused)) char *key) {
  at_wifi_puts("WiFi not available\r\n");
  return true;
}
#else  
static bool is_pico_w = false;
#include "pico/cyw43_arch.h"

// The LED hangs on the cyw43 chip, and writing it needs the cyw43 lock, which
// other work can hold for a while. So the timer only sets the state, and the
// cyw43 context writes it: the timer task never waits for that lock.
static volatile bool led_state_w;   // the state the next write sets

static void led_write_w(__attribute__((unused)) async_context_t *context,
                        __attribute__((unused)) async_when_pending_worker_t *worker) {
  cyw43_arch_gpio_put(CYW43_WL_GPIO_LED_PIN, led_state_w);   // runs in the cyw43 context
}

static async_when_pending_worker_t led_worker_w = { .do_work = led_write_w };

static void led_timer_w(__attribute__((unused)) TimerHandle_t pxTimer) {
  static char state = 0;
  switch(inifile_option_get(INIFILE_OPTION_LED)) {
  case 0:    
    led_state_w = state & 1;   // blink
    break;
  case 1:    
    led_state_w = 1;
    break;
  case 2:    
    led_state_w = 0;
    break;
  }
  // never blocks, the write follows when the cyw43 context is free
  async_context_set_work_pending(cyw43_arch_async_context(), &led_worker_w);
    
  state = !state;
}

// Sets a 32-bit setting (iovar) of the WiFi chip: the name with its NUL, then the value
// in little endian.
static int wifi_set_iovar_u32(const char *name, uint32_t val) {
  uint8_t buf[32];
  size_t len = strlen(name) + 1;
  if(len + 4 > sizeof(buf)) return -1;
  memcpy(buf, name, len);
  for(int i=0;i<4;i++) buf[len+i] = (val >> (8*i)) & 0xff;
  return cyw43_ioctl(&cyw43_state, CYW43_IOCTL_SET_VAR, len + 4, buf, CYW43_ITF_STA);
}

#ifdef ENABLE_CORE_STORE
// ---- choosing a network from the menu (../wifi_setup.c) --------------------
static char chosen_ssid[WS_SSID], chosen_pass[WS_PASS];   // tried first from then on
static char trial_ssid[WS_SSID], trial_pass[WS_PASS];     // being tried now
static volatile bool wifi_choosing;       // the user's attempt has the radio
static volatile int wifi_choice_state;
static volatile bool wifi_off;            // disconnected from the menu
// networks forgotten from the menu are not joined again, not even one built in
#define WIFI_FORGOTTEN "/sd/wifi_forgotten.txt"
static char forgotten[600];
static bool forgotten_read;

bool mcu_hw_wifi_off(void) { return wifi_off; }

static void forgotten_load(void) {
  static FIL f;
  UINT n = 0;
  if(forgotten_read) return;
  sdc_lock();
  if(f_open(&f, WIFI_FORGOTTEN, FA_OPEN_EXISTING | FA_READ) == FR_OK) {
    if(f_read(&f, forgotten, sizeof(forgotten) - 1, &n) != FR_OK) n = 0;
    f_close(&f);
  }
  sdc_unlock();
  forgotten[n] = 0;
  forgotten_read = true;
}
static bool wifi_forgotten(const char *name) {
  forgotten_load();
  return ws_listed(forgotten, name);
}

// "text" in place of the file; the card's lock is the caller's
static bool card_replace(const char *path, const char *text) {
  static FIL f;
  UINT done = 0;
  if(f_open(&f, path, FA_CREATE_ALWAYS | FA_WRITE) != FR_OK) return false;
  // this card reports errors on closing although the file is written
  bool ok = f_write(&f, text, strlen(text), &done) == FR_OK && done == strlen(text);
  f_close(&f);
  return ok;
}

static bool forgotten_change(const char *name, bool add) {
  static char fresh[sizeof(forgotten)];
  forgotten_load();
  if(!add && !ws_listed(forgotten, name)) return true;
  if(!ws_list_change(forgotten, name, add, fresh, sizeof(fresh))) return false;
  strcpy(forgotten, fresh);
  sdc_lock();
  bool ok = card_replace(WIFI_FORGOTTEN, forgotten);
  sdc_unlock();
  return ok;
}

static int choose_scan_result(void *env, const cyw43_ev_scan_result_t *r) {
  (void)env;
  if(r) ws_found(r->ssid, r->ssid_len, r->rssi);
  return 0;
}
static void choose_scan_start(void) {
  static cyw43_wifi_scan_options_t options;
  if(!cyw43_wifi_scan_active(&cyw43_state))
    cyw43_wifi_scan(&cyw43_state, &options, NULL, choose_scan_result);
}
static bool choose_scanning(void) { return cyw43_wifi_scan_active(&cyw43_state); }

// Leaves the network and drops the address, so that the next join is judged by
// itself and asks for an address again (ws_leave(), ../wifi_setup.c).
static void radio_leave(void) {
  cyw43_wifi_leave(&cyw43_state, CYW43_ITF_STA);
}
static bool radio_gone(void) {
  return cyw43_wifi_link_status(&cyw43_state, CYW43_ITF_STA) == CYW43_LINK_DOWN;
}
static void radio_drop(void) {
  cyw43_arch_lwip_begin();
  netif_set_link_down(&cyw43_state.netif[CYW43_ITF_STA]);
  netif_set_addr(&cyw43_state.netif[CYW43_ITF_STA], IP4_ADDR_ANY4,
                 IP4_ADDR_ANY4, IP4_ADDR_ANY4);
  cyw43_arch_lwip_end();
  network_status &= ~(NETWORK_STATUS_UP | NETWORK_STATUS_HAS_ADDR);
}
static void radio_wait(int ms) { vTaskDelay(pdMS_TO_TICKS(ms)); }
static void wifi_leave_now(void) {
  static const ws_radio_t radio = { radio_leave, radio_gone, radio_drop, radio_wait };
  ws_leave(&radio);
}

static bool wifi_connect_now(char *ssid, char *key);
static void choose_connect_task(void *parms) {
  (void)parms;
  network_status |= NETWORK_STATUS_WIFI_AUTO;
  wifi_user_task = xTaskGetCurrentTaskHandle();
  if(wifi_joining) xSemaphoreTake(wifi_joining, portMAX_DELAY);
  wifi_leave_now();
  bool joined = wifi_connect_now(trial_ssid, trial_pass);
  wifi_user_task = NULL;
  if(wifi_joining) xSemaphoreGive(wifi_joining);
  if(joined) {          // only what has worked is kept, here and on the card
    strcpy(chosen_ssid, trial_ssid);
    strcpy(chosen_pass, trial_pass);
  }
  wifi_choice_state = joined ? 1 : -1;
  wifi_choosing = false;
  vTaskDelete(NULL);
}
static void choose_connect_start(const char *ssid, const char *pass) {
  wifi_off = false;
  snprintf(trial_ssid, sizeof(trial_ssid), "%s", ssid);
  snprintf(trial_pass, sizeof(trial_pass), "%s", pass);
  wifi_choice_state = 0;
  wifi_choosing = true;
  if(xTaskCreate(choose_connect_task, "WiFi choose", 2048, NULL, tskIDLE_PRIORITY + 1, NULL) != pdPASS) {
    wifi_choosing = false;
    wifi_choice_state = -1;
  }
}
static int choose_connect_state(void) { return wifi_choice_state; }

// config.ini as it is on the card ("" when there is none); the lock is the caller's
static char config_old[1600], config_new[1800];
static bool config_read(void) {
  static FIL f;
  UINT n = 0;
  bool ok = true;
  if(f_open(&f, "/sd/config.ini", FA_OPEN_EXISTING | FA_READ) == FR_OK) {
    ok = f_size(&f) < sizeof(config_old) &&
         f_read(&f, config_old, sizeof(config_old) - 1, &n) == FR_OK;
    f_close(&f);
  }
  config_old[ok ? n : 0] = 0;
  return ok;
}

// config.ini on the card, with this network in its [wifi] section
static bool choose_save(const char *ssid, const char *pass) {
  sdc_lock();
  bool ok = config_read() &&
    ws_config_text(config_old, ssid, pass, config_new, sizeof(config_new)) &&
    card_replace("/sd/config.ini", config_new);
  sdc_unlock();
  if(ok) forgotten_change(ssid, false);
  return ok;
}
static uint32_t choose_now(void) { return xTaskGetTickCount() * portTICK_PERIOD_MS; }

static bool choose_connected(void) {
  return (network_status & NETWORK_STATUS_WIFI) && mcu_hw_network_up() &&
         cyw43_tcpip_link_status(&cyw43_state, CYW43_ITF_STA) == CYW43_LINK_UP;
}

static void choose_disconnect(void) {
  wifi_off = true;
  wifi_leave_now();
}

static bool wifi_try_known(void);
static void rejoin_task(void *parms) {
  (void)parms;
  wifi_choice_state = wifi_try_known() ? 1 : -1;
  wifi_choosing = false;
  vTaskDelete(NULL);
}
static void choose_rejoin_start(void) {
  wifi_off = false;
  wifi_choice_state = 0;
  wifi_choosing = true;
  if(xTaskCreate(rejoin_task, "WiFi rejoin", 2048, NULL, tskIDLE_PRIORITY + 1, NULL) != pdPASS) {
    wifi_choosing = false;
    wifi_choice_state = -1;
  }
}

// the network joined now or last, else the one the card names
static bool choose_known(char *name) {
  if(wifi_name[0] && !wifi_forgotten(wifi_name)) {
    snprintf(name, WS_SSID, "%s", wifi_name);
    return true;
  }
  sdc_lock();
  bool found = config_read() && ws_config_ssid(config_old, name);
  sdc_unlock();
  return found && !wifi_forgotten(name);
}

static bool choose_forget(const char *name) {
  bool ok = forgotten_change(name, true);
  sdc_lock();
  // its key leaves the card too
  if(config_read() &&
     ws_config_without(config_old, name, config_new, sizeof(config_new))) {
    if(strcmp(config_old, config_new))
      ok = card_replace("/sd/config.ini", config_new) && ok;
  } else
    ok = false;
  sdc_unlock();
  if(!strcmp(chosen_ssid, name)) chosen_ssid[0] = chosen_pass[0] = 0;
  if(!strcmp(wifi_name, name)) {
    if(choose_connected()) wifi_leave_now();
    wifi_name[0] = 0;
  }
  return ok;
}

bool mcu_hw_wifi_setup_page(ls_line_t line, void *context, uint8_t action) {
  static const ws_platform_t platform = { choose_scan_start, choose_scanning,
    choose_connect_start, choose_connect_state, choose_save, choose_now,
    choose_connected, mcu_hw_wifi_off, choose_disconnect, choose_rejoin_start,
    choose_known, choose_forget };
  static bool ready;
  if(!ready) { ws_init(&platform); ready = true; }
  return ws_page(line, context, action);
}
#endif

#ifdef ENABLE_CORE_STORE
// ---- the About page: what this machine is made of --------------------------
#include "pico/unique_id.h"
#include "hardware/clocks.h"
#include "pico/platform.h"
#include "pico/bootrom.h"
#include "../loader_proto.h"
#include "../loader_service.h"
#include "../gowin.h"

void mcu_hw_about(ls_line_t line, void *context) {
  static char text[64];
#define SAY(...) do { snprintf(text, sizeof(text), __VA_ARGS__); \
    line(context, LP_LINE_TEXT, 0, text); } while(0)
  const uint8_t *tang = ls_board_id();
  SAY("VIDEO BOARD: SIPEED TANG NANO 20K");
  // all noughts or all ones: the chip did not say
  bool any = false, all = true;
  for(int i = 3; i < LP_BOARD_BYTES; i++) {
    if(tang[i]) any = true;
    if(tang[i] != 0xff) all = false;
  }
  if(any && !all)
    SAY("SERIAL NUMBER: %02X%02X%02X%02X%02X%02X%02X%02X", tang[3], tang[4], tang[5],
        tang[6], tang[7], tang[8], tang[9], tang[10]);
  else
    SAY("SERIAL NUMBER: NOT REPORTED");
  SAY("FPGA: GOWIN GW2AR-18C, 20736 LOGIC CELLS");
  if(gowin_idcode()) SAY("FPGA ID CODE: %08lX", (unsigned long)gowin_idcode());
  // the menu says how much of its own memory is spare; an older one does not
  uint32_t spare = ls_menu_spare();
  SAY(spare ? "MEMORY: 8 MB, 4 MB OF IT FOR MUSIC" : "MEMORY: 8 MB");
  if(tang[0] && tang[0] != 0xff && tang[2] >= 0x10 && tang[2] < 0x20)
    SAY("FLASH: %u MB, MAKER %02X, TYPE %02X", 1u << (tang[2] - 0x14), tang[0], tang[1]);
  SAY("MENU PROCESSOR: RISC-V, 74 MHZ, 64 KB");
  if(spare) SAY("MENU MEMORY SPARE: %lu BYTES", (unsigned long)spare);
  SAY("VIDEO: HDMI, 1280X720");
  SAY(" ");
  char serial[2 * PICO_UNIQUE_BOARD_ID_SIZE_BYTES + 1];
  pico_get_unique_board_id_string(serial, sizeof(serial));
  SAY("COMPANION: RASPBERRY PI PICO 2 W");
  SAY("SERIAL NUMBER: %s", serial);
  SAY("PROCESSOR: RP2350 REVISION %u, %lu MHZ", (unsigned)rp2350_chip_version(),
      (unsigned long)(clock_get_hz(clk_sys) / 1000000));
  SAY("BOOT ROM VERSION: %u", (unsigned)rp2350_rom_version());
  SAY("MEMORY: 520 KB, %u KB FREE", (unsigned)(xPortGetFreeHeapSize() / 1024));
  SAY("LEAST FREE SINCE START: %u KB",
      (unsigned)(xPortGetMinimumEverFreeHeapSize() / 1024));
  SAY("FLASH: %u MB", (unsigned)(PICO_FLASH_SIZE_BYTES >> 20));
  uint8_t mac[6];
  if(!cyw43_wifi_get_mac(&cyw43_state, CYW43_ITF_STA, mac))
    SAY("WI-FI ADDRESS: %02X:%02X:%02X:%02X:%02X:%02X",
        mac[0], mac[1], mac[2], mac[3], mac[4], mac[5]);
  SAY(" ");
#undef SAY
}
#endif

// The networks this board knows, tried in turn: config.ini's, then any built in.
static bool wifi_try_known(void) {
  bool connected = false;
#if defined(DEBUG_WIFI_FALLBACK)
  // several networks to try: do not wait long for one that is not here
  wifi_join_timeout_ms = 10000;
#endif
#ifdef ENABLE_CORE_STORE
  if(chosen_ssid[0]) {
    network_status |= NETWORK_STATUS_WIFI_AUTO;
    if(mcu_hw_wifi_connect(chosen_ssid, chosen_pass)) return true;
  }
#endif
#ifdef ENABLE_CORE_STORE
  if(wifi_off) return false;
#define WIFI_WANTED(name) (!wifi_off && !wifi_forgotten(name))
#else
#define WIFI_WANTED(name) true
#endif
  if(inifile_config_has("wifi", "ssid") && inifile_config_has("wifi", "pass") &&
     WIFI_WANTED(inifile_config_get_str("wifi", "ssid"))) {
    network_status |= NETWORK_STATUS_WIFI_AUTO;

    debugf("Connecting to WiFi '%s'", inifile_config_get_str("wifi", "ssid"));

    connected = mcu_hw_wifi_connect(inifile_config_get_str("wifi", "ssid"),
				    inifile_config_get_str("wifi", "pass"));
    if(!connected) debugf("failed");
  }
#if defined(DEBUG_WIFI_FALLBACK)
  // Debug builds also carry up to two networks compiled in (see
  // system/build.sh), tried in order when config.ini names none or its
  // network is out of range. This puts WiFi keys into the firmware image:
  // never distribute such a build.
  static const struct { char *ssid; char *key; } fallback[] = {
    { DEBUG_WIFI_FALLBACK_SSID,  DEBUG_WIFI_FALLBACK_PASS },
    { DEBUG_WIFI_FALLBACK_SSID2, DEBUG_WIFI_FALLBACK_PASS2 },
  };
  // a quick round first, then a patient one for a slow access point
  for(int i=0; i<4 && !connected; i++) {
    if(i == 2) wifi_join_timeout_ms = WIFI_JOIN_TIMEOUT_MS;
    if(!fallback[i%2].ssid[0] || !WIFI_WANTED(fallback[i%2].ssid)) continue;
    debugf("Trying compiled-in WiFi network %d", i%2+1);
    network_status |= NETWORK_STATUS_WIFI_AUTO;
    connected = mcu_hw_wifi_connect(fallback[i%2].ssid, fallback[i%2].key);
  }
  wifi_join_timeout_ms = WIFI_JOIN_TIMEOUT_MS;
#endif
#ifdef ENABLE_CORE_STORE
  if(connected && wifi_off) {   // disconnected while this was joining
    wifi_leave_now();
    connected = false;
  }
#endif
  if(!connected) {
    network_status &= ~NETWORK_STATUS_WIFI_AUTO;
    debugf("No WiFi connection");
  }

  return connected;
}

// The join used to be tried for a short while at start-up and then never again,
// leaving the board off the network until it was restarted. Keeps trying, and
// rejoins after a drop that the chip does not mend by itself.
#define WIFI_RETRY_MS 20000
static void wifi_keep_task(void *started_down) {
  int down = started_down ? 1 : 0;
  for(;;) {
    vTaskDelay(pdMS_TO_TICKS(WIFI_RETRY_MS));
    if(cyw43_tcpip_link_status(&cyw43_state, CYW43_ITF_STA) == CYW43_LINK_UP)
      down = 0;
#ifdef ENABLE_CORE_STORE
    else if(wifi_choosing || wifi_off) down = 0;
#endif
    else if(++down >= 2) {
      debugf("WiFi: not connected, trying again");
      wifi_try_known();
      down = 1;             // and again after one more wait
    }
  }
}

#ifdef ENABLE_BLUETOOTH
// Bluetooth shares the radio with Wi-Fi, so it is switched on (and paired pads
// called) only once the server has been tried, or Wi-Fi has failed, or after this
#define PADS_WAIT_MS 30000
static void call_pads_once(void) {
  static bool called;
  taskENTER_CRITICAL();
  bool first = !called;
  called = true;
  taskEXIT_CRITICAL();
  if(first) bluetooth_call_paired();
}
static void pads_waited(__attribute__((unused)) TimerHandle_t timer) {
  call_pads_once();
}
#endif

void mcu_hw_network_settled(void) {
#ifdef ENABLE_BLUETOOTH
  call_pads_once();
#endif
}

static void mcu_hw_wifi_init(void) {
#ifdef PICO_RP2350
  debugf("Detected Pico2-W");
#else
  debugf("Detected Pico-W");
#endif

  if(cyw43_arch_init_with_country(CYW43_COUNTRY_GERMANY)) {
    debugf("WiFi failed to initialise");
    return;
  }
  
  debugf("WiFi initialised");
  boot_note("wifi: radio started");
  wifi_joining = xSemaphoreCreateMutex();
  network_status |= (NETWORK_STATUS_TCPIP_INIT | NETWORK_STATUS_WIFI);

  sntp_servermode_dhcp(!inifile_config_has("ntp", "ip"));
  
  cyw43_arch_enable_sta_mode();
  debugf("STA mode enabled");

  cyw43_wifi_pm(&cyw43_state, CYW43_PERFORMANCE_PM);

  // After a reset the access point may still hold the old association. Some (seen on a
  // Qualcomm based one) then drop the first authentication while they clear it. Phones send
  // it again within 200 ms. The chip does the same once it may retry the join (default 0).
  if(wifi_set_iovar_u32("assoc_retry_max", 3))
    debugf("WiFi: assoc_retry_max not set");

  // the LED timer hands its writes to the cyw43 context, see led_timer_w()
  async_context_add_when_pending_worker(cyw43_arch_async_context(), &led_worker_w);
  TimerHandle_t led_timer_handle =
    xTimerCreate("LED timer (W)", pdMS_TO_TICKS(200), pdTRUE,
		 NULL, led_timer_w);
  xTimerStart(led_timer_handle, 0);

  netif_set_status_callback(netif_default, netif_status_callback);

#ifdef ENABLE_BLUETOOTH
  // set up now (it needs nothing from config.ini); switched on later
  bluetooth_init();
#endif

#ifdef ENABLE_BLUETOOTH
  // however the network fares, controllers work after this long. Without the
  // timer they are not kept waiting at all
  TimerHandle_t pads = xTimerCreate("pads", pdMS_TO_TICKS(PADS_WAIT_MS), pdFALSE,
                                    NULL, pads_waited);
  if(!pads || xTimerStart(pads, 0) != pdPASS) call_pads_once();
#endif

  // after a cold start com_task reads config.ini only once the FPGA
  // is up, so wait for it before deciding whether to connect. Without
  // an FPGA it waits until com_task detects one and restarts
  if(!inifile_config_is_read()) {
    debugf("WiFi: waiting for the configuration from the card");
    inifile_config_wait();
    debugf("WiFi: configuration is available");
  }
  boot_note("wifi: settings read");

  bool connected = wifi_try_known();
#ifdef ENABLE_BLUETOOTH
  // With a network the server is tried first (mcu_hw_network_settled)
  if(!connected) call_pads_once();
#endif
  xTaskCreate(wifi_keep_task, "WiFi keep", 2048, (void *)(uintptr_t)!connected,
              tskIDLE_PRIORITY + 1, NULL);

  //  ntp_setup(NULL);
  
#ifdef ENABLE_BLUETOOTH
  // this will actually never return. But that is no problem
  // as this task is only needed for wifi init
  bluetooth_run();
#endif
}

static const char *auth_mode_str(int authmode) {
  static const struct { int mode; char *str; } mode_str[] = {
    { 0, "OPEN" },
    { 1, "WEP"  },
    { 2, "WPA2 PSK"  },
    { 3, "WPA WPA2 PSK"  },
    { 4, "WPA PSK"  },
    { 5, "ENTERPRISE"  },
    { 6, "WPA3 PSK"  },
    { 7, "WPA2 WPA3 PSK"  },
    { -1, "<unknown>" }
  };

  int i;
  for(i=0;mode_str[i].mode != -1;i++)
    if(mode_str[i].mode == authmode)
      return mode_str[i].str;

  return mode_str[i].str;
}

static mcu_hw_wifi_scan_cb_func wifi_scan_cb = NULL;
static int scan_result(__attribute__((unused)) void *env, const cyw43_ev_scan_result_t *result) {
  if (result) {
    char str[74];
    
    debugf("ssid: %s rssi: %d chan: %d sec: %u",
	   result->ssid, result->rssi, result->channel,
	   result->auth_mode);

    if(wifi_scan_cb) {
      // allocate reply. It's up to the callee to free this
      mcu_hw_scan_result_t *res = pvPortMalloc(sizeof(mcu_hw_scan_result_t));
      char *ssid = pvPortMalloc(sizeof(strlen(result->ssid)+1));
      strcpy(ssid, result->ssid);
      res->ssid = ssid;
			       
      wifi_scan_cb(res);
    } else {     
      snprintf(str, sizeof(str), "SSID %s, RSSI %d, CH %d, %s\r\n",
	       result->ssid, result->rssi, result->channel,
	       auth_mode_str(result->auth_mode));
      
      at_wifi_puts(str);
    }
  }
  return 0;
}

char mcu_hw_wifi_scan_start(mcu_hw_wifi_scan_cb_func cb) {
  cyw43_wifi_scan_options_t scan_options = {0};
  wifi_scan_cb = cb;
  int err = cyw43_wifi_scan(&cyw43_state, &scan_options, NULL, scan_result);
  if(err) {
    debugf("Scan failed");
    return -1;
  }
  return 0;
}

static bool wifi_available(void) {
  // refuse to scan wifi stack has not been initialized or it's
  // not a wifi setup (but usb ethernet)
  if(!(network_status & NETWORK_STATUS_TCPIP_INIT) ||
     !(network_status & NETWORK_STATUS_WIFI)) {

    if(!(network_status & NETWORK_STATUS_TCPIP_INIT)) {
      debugf("Ignoring WiFi command since TCP stack is not initialized");
      at_wifi_puts("TCPIP not available\r\n");
    } else if(!(network_status & NETWORK_STATUS_WIFI)) {
      debugf("Ignoring WiFi command since network hardware is not wifi");
      at_wifi_puts("WiFi not available\r\n");
    }    
    return false;
  }  
  return true;
}

void mcu_hw_wifi_scan(void) {
  if(!wifi_available()) return;
  
  debugf("WiFi: Performing scan");

  cyw43_wifi_scan_options_t scan_options = {0};
  wifi_scan_cb = NULL;
  int err = cyw43_wifi_scan(&cyw43_state, &scan_options, NULL, scan_result);
  if(err) {
    at_wifi_puts("Scan failed\r\n");
    return;
  }

  at_wifi_puts("Scanning...\r\n");  

  while(cyw43_wifi_scan_active(&cyw43_state))
    vTaskDelay(pdMS_TO_TICKS(10));
}

// Joins and waits for the link, a replacement for cyw43_arch_wifi_connect_timeout_ms().
// When the chip retries a failed authentication (assoc_retry_max), the driver reports the
// failure for a few milliseconds before the retry succeeds, and the SDK function takes that
// as final. Here a failure counts only once it has held for a second. Returns PICO_OK or a
// PICO_ERROR_* code like the SDK function.
static int wifi_join(const char *ssid, const char *key, uint32_t timeout_ms) {
  // start the join, the chip and the driver work on it in the background
  int err = cyw43_arch_wifi_connect_async(ssid, key, CYW43_AUTH_WPA2_AES_PSK);
  if(err) return err;

  TickType_t start = xTaskGetTickCount(), fail_since = 0;
  bool failing = false;            // the link status has been negative since fail_since
  for(;;) {
    if(wifi_user_task && wifi_user_task != xTaskGetCurrentTaskHandle())
      return PICO_ERROR_CONNECT_FAILED;   // the user is choosing: give way
    // the driver's view of the join, polled every 10 ms
    int status = cyw43_tcpip_link_status(&cyw43_state, CYW43_ITF_STA);
    TickType_t now = xTaskGetTickCount();

    // joined, keys exchanged and an IP address from DHCP: done
    if(status == CYW43_LINK_UP)
      return PICO_OK;

    if(status == CYW43_LINK_NONET) {
      // no access point with this SSID found (out of range or not up yet): start the
      // join again, as the SDK function does
      failing = false;
      err = cyw43_arch_wifi_connect_async(ssid, key, CYW43_AUTH_WPA2_AES_PSK);
      if(err) return err;
    } else if(status < 0) {
      // BADAUTH or FAIL. After an unanswered authentication the driver shows BADAUTH while
      // the chip already sends the authentication again, and a good answer turns the state
      // back to joining. Only a failure that lasts for a second is final, e.g. FAIL once
      // the chip has given up.
      if(!failing) { failing = true; fail_since = now; }
      else if(now - fail_since >= pdMS_TO_TICKS(1000))
        return status == CYW43_LINK_BADAUTH ? PICO_ERROR_BADAUTH : PICO_ERROR_CONNECT_FAILED;
    } else
      failing = false;             // still joining, or joined and waiting for DHCP

    // no link within the time limit, e.g. a wrong key: the driver keeps joining and
    // reports no failure state for that
    if(now - start >= pdMS_TO_TICKS(timeout_ms))
      return PICO_ERROR_TIMEOUT;
    vTaskDelay(pdMS_TO_TICKS(10));
  }
}

// The cyw43 driver always starts DHCP on the STA interface. Apply the
// [NETWORK] section of config.ini the same way netif_up() does for usb ethernet.
static void wifi_apply_network_config(void) {
  if(inifile_config_get_int("network", "mode", 1) == 1) return;  // dhcp (default)

  ip_addr_t ipaddr, netmask, gw;
  ip_addr_set_ip4_u32(&ipaddr, htonl(inifile_config_get_ip("network", "ip", 0xc0a80002)));
  ip_addr_set_ip4_u32(&netmask, htonl(inifile_config_get_ip("network", "mask", 0xffffff00)));
  ip_addr_set_ip4_u32(&gw, htonl(inifile_config_get_ip("network", "gw", 0xc0a80001)));

  struct netif *netif = &cyw43_state.netif[CYW43_ITF_STA];
  cyw43_arch_lwip_begin();
  dhcp_stop(netif);
  netif_set_addr(netif, ip_2_ip4(&ipaddr), ip_2_ip4(&netmask), ip_2_ip4(&gw));
  netif_set_static_dns();
  cyw43_arch_lwip_end();
  debugf("WiFi: static ip %s", ip4addr_ntoa(netif_ip4_addr(netif)));
}

static bool wifi_connect_now(char *ssid, char *key) {
  if(!wifi_available()) return false;

  wifi_apply_network_config();

  debugf("WiFI: connect to %s", ssid);
  
  if(!(network_status & NETWORK_STATUS_WIFI_AUTO))
    at_wifi_puts("Connecting...");
  
  boot_note("wifi: joining %.24s", ssid);
  int err = wifi_join(ssid, key, wifi_join_timeout_ms);
  boot_note(err ? "wifi: that did not join (%d)" : "wifi: joined", err);
  if(err) {
    debugf("WiFI: connect failed, error %d", err);
    // the chip keeps rejoining in the background otherwise (wrong key: every few seconds)
    cyw43_wifi_leave(&cyw43_state, CYW43_ITF_STA);
    if(!(network_status & NETWORK_STATUS_WIFI_AUTO))
      at_wifi_puts("\r\nConnection failed!\r\n");

    return false;
  } else {
    if(!(network_status & NETWORK_STATUS_WIFI_AUTO))
      at_wifi_puts("\r\nConnected\r\n");
    
    network_status |= NETWORK_STATUS_UP;
    snprintf(wifi_name, sizeof(wifi_name), "%s", ssid);
  }
  return true;
}

bool mcu_hw_wifi_connect(char *ssid, char *key) {
  if(wifi_joining) xSemaphoreTake(wifi_joining, portMAX_DELAY);
  bool joined = wifi_connect_now(ssid, key);
  if(wifi_joining) xSemaphoreGive(wifi_joining);
  return joined;
}
#endif

#include "lwip/dns.h"
#include "lwip/pbuf.h"
#include "lwip/tcp.h"

static bool network_available(void) {
  // refuse to scan wifi stack has not been initialized or it's
  // not a wifi setup (but usb ethernet)
  if(!(network_status & NETWORK_STATUS_TCPIP_INIT) ||
     !(network_status & NETWORK_STATUS_UP)) {

    if(!(network_status & NETWORK_STATUS_TCPIP_INIT)) {
      debugf("Ignoring command since TCP stack is not initialized");
      at_wifi_puts("TCPIP not available\r\n");
    } else if(!(network_status & NETWORK_STATUS_UP)) {
      debugf("Ignoring command since network is down or disconnected");
      at_wifi_puts("Network not available\r\n");
    }    
    return false;
  }  
  return true;
}

static struct tcp_pcb *tcp_pcb = NULL;

static err_t mcu_tcp_connected( __attribute__((unused)) void *arg, __attribute__((unused)) struct tcp_pcb *tpcb, err_t err) {
  if (err != ERR_OK) {
    debugf("connect failed %d\n", err);
    return ERR_OK;
  }
  
  debugf("Connected");
  at_wifi_puts("Connected\r\n");
  network_status |= NETWORK_STATUS_TCP_CONNECTED;
  return ERR_OK;
}

// when using irq driven wifi, the tcp socket interface needs to be protected
// by a semaphore
static inline void lwip_check(void) {
  if(network_status & NETWORK_STATUS_WIFI)
    cyw43_arch_lwip_check();
}

static inline void lwip_begin(void) {
  if(network_status & NETWORK_STATUS_WIFI)
    cyw43_arch_lwip_begin();
}

static inline void lwip_end(void) {
  if(network_status & NETWORK_STATUS_WIFI)
    cyw43_arch_lwip_end();
}

static void mcu_tcp_err(__attribute__((unused)) void *arg, err_t err) {
  if( err == ERR_RST) {
    debugf("tcp connection reset");
    at_wifi_puts("\r\nNO CARRIER\r\n");
    network_status &= ~NETWORK_STATUS_TCP_CONNECTED;
  } else if (err == ERR_ABRT) {
    debugf("err abort");
    at_wifi_puts("Connection failed\r\n");
    network_status &= ~NETWORK_STATUS_TCP_CONNECTED;
  } else {
    debugf("tcp_err %d", err);
  }
}

err_t mcu_tcp_recv(__attribute__((unused)) void *arg, struct tcp_pcb *tpcb, struct pbuf *p, __attribute__((unused)) err_t err) {
  if (!p) {
    debugf("No data, disconnected?");
    at_wifi_puts("\r\nNO CARRIER\r\n");
    network_status &= ~NETWORK_STATUS_TCP_CONNECTED;
    return ERR_OK;
  }

  // this method is callback from lwIP, so cyw43_arch_lwip_begin is not required, however you
  // can use this method to cause an assertion in debug mode, if this method is called when
  // cyw43_arch_lwip_begin IS needed
  lwip_check();
  if (p->tot_len > 0) {
    // debugf("recv %d err %d", p->tot_len, err);

    for (struct pbuf *q = p; q != NULL; q = q->next)
      at_wifi_puts_n(q->payload, q->len);
    
    tcp_recved(tpcb, p->tot_len);
  }
  pbuf_free(p);
  
  return ERR_OK;
}

static void mcu_tcp_connect(const ip_addr_t *ipaddr, int port) {
  if(!network_available()) return;

  debugf("Connecting to IP %s %d", ipaddr_ntoa(ipaddr), port);
  
  // the address was resolved and we can connect
  tcp_pcb = tcp_new_ip_type(IP_GET_TYPE(ipaddr));
  if (!tcp_pcb) {    
    debugf("Unable to create pcb");
    at_wifi_puts("Connection failed!\r\n");
    return;
  }

  tcp_recv(tcp_pcb, mcu_tcp_recv);
  tcp_err(tcp_pcb, mcu_tcp_err);
  
  lwip_begin();
  err_t err = tcp_connect(tcp_pcb, ipaddr, port, mcu_tcp_connected);
  lwip_end();

  if(err) {
    debugf("tcp_connect() failed"); 
    at_wifi_puts("Connection failed!\r\n");
  }
}

void mcu_hw_tcp_disconnect(void) {
  if(!network_available()) return;
  
  if(!(network_status & NETWORK_STATUS_TCP_CONNECTED))
    at_wifi_puts("Not connected!\r\n");
  else
    tcp_close(tcp_pcb);
}

// Call back with a DNS result
static void dns_found(__attribute__((unused)) const char *hostname, const ip_addr_t *ipaddr, void *arg) {
  if (ipaddr) {
    at_wifi_puts("Using address ");
    at_wifi_puts(ipaddr_ntoa(ipaddr));
    at_wifi_puts("\r\n");

    mcu_tcp_connect(ipaddr, *(int*)arg);
  } else
    at_wifi_puts("Cannot resolve host\r\n");
}

void mcu_hw_tcp_connect(char *host, int port) {
  static int lport;
  static ip_addr_t address;

  if(!network_available()) return;

  lport = port;
  debugf("connecting to %s %d", host, lport);
  
  lwip_begin();
  int err = dns_gethostbyname(host, &address, dns_found, &lport);
  lwip_end();

  if(err != ERR_OK && err != ERR_INPROGRESS) {
    debugf("DNS error");
    at_wifi_puts("Cannot resolve host\r\n");
    return;
  }

  if(err == ERR_OK)
    mcu_tcp_connect(&address, port);

  else if(err == ERR_INPROGRESS) 
    debugf("DNS in progress");
}

bool mcu_hw_tcp_data(unsigned char byte) {
  if(network_status & NETWORK_STATUS_TCP_CONNECTED) {
    lwip_begin();
    err_t err = tcp_write(tcp_pcb, &byte, 1, TCP_WRITE_FLAG_COPY);
    lwip_end();
    if (err != ERR_OK) debugf("Failed to write data %d", err);

    return true;
  }
    
  return false;  // data has not been processed (we are not connected)
}

#ifndef WS2812_PIN
// the LED PIN is not defined if we build for a pico-w. But we
// detect the wireless chip and know when running on the regular pico
#ifndef PICO_DEFAULT_LED_PIN
#define PICO_DEFAULT_LED_PIN 25
#endif

static void led_timer(__attribute__((unused)) TimerHandle_t pxTimer) {
  switch(inifile_option_get(INIFILE_OPTION_LED)) {
  case 0:    
    gpio_xor_mask( 1u << PICO_DEFAULT_LED_PIN );
    break;
  case 1:    
    gpio_set_mask( 1u << PICO_DEFAULT_LED_PIN );
    break;
  case 2:    
    gpio_clr_mask( 1u << PICO_DEFAULT_LED_PIN );
    break;
  }
}
#endif

void mcu_hw_main_loop(void) {
  /* Start the tasks and timer running. */  
  vTaskStartScheduler();
  
  /* If all is well, the scheduler will now be running, and the following
     line will never be reached.  If the following line does execute, then
     there was insufficient FreeRTOS heap memory available for the Idle and/or
     timer tasks to be created.  See the memory management section on the
     FreeRTOS web site for more details on the FreeRTOS heap
     http://www.freertos.org/a00111.html. */

  for( ;; );
}

// A task whose stack ran out: its name is kept over the restart for DLSTATS
#define OVERFLOW_MAGIC 0x53544b21u
static struct { uint32_t magic; char name[configMAX_TASK_NAME_LEN]; }
  __uninitialized_ram(overflowed);

void vApplicationStackOverflowHook(TaskHandle_t task, char *name) {
  (void)task;
  strncpy(overflowed.name, name, sizeof(overflowed.name) - 1);
  overflowed.name[sizeof(overflowed.name) - 1] = 0;
  overflowed.magic = OVERFLOW_MAGIC;
  watchdog_reboot(0, 0, 0);
  for(;;) ;
}

#ifdef ENABLE_WIFI
// the adc is used to determine the Pico type (W or not)
#include "hardware/adc.h"

static void wifi_task(__attribute__((unused)) void *parms) {
  debugf("WiFi init task ...");

  // wifi init only returns if bluetooth is not enabled. Otherwise
  // it will run the bluetooth main loop
  mcu_hw_wifi_init();

  // only used for init
  vTaskDelete(NULL);
}

#ifdef ENABLE_JTAG
#if defined(DEBUG_JTAG_NETWORK_TOOLS) && defined(ENABLE_WIFI)
// Serves the RAM-based jtag log (see gowin_get_jtag_log()) over plain
// TCP, so it can be read in full from a Mac/PC with e.g. `nc <ip>
// 6666` instead of squinting at a handful of truncated lines on the
// OSD. Uses the lwip_* names directly rather than the POSIX aliases
// (socket/bind/...), which lwIP only guarantees for LWIP_COMPAT_SOCKETS.
//
// Both this and the raw JTAG console below are unauthenticated
// plaintext TCP servers that read internal logs and/or directly
// bit-bang the FPGA's JTAG pins - debug-only, gated behind
// DEBUG_JTAG_NETWORK_TOOLS, off by default. The raw console also has
// no locking against a concurrent real core-load using the same GPIO
// pins; don't use both at once.
#include "lwip/sockets.h"

#define JTAGLOG_SERVER_PORT 6666

static void jtaglog_server_task(__attribute__((unused)) void *parms) {
  // this task is created right after mcu_hw_jtag_init(), well before
  // wifi_task has brought up the TCP/IP stack (xTaskCreate() only
  // schedules a task, it doesn't run it) - wait for a real IP before
  // touching sockets, since an early lwip_socket() can fail here with
  // no later retry
  while(!(network_status & NETWORK_STATUS_HAS_ADDR))
    vTaskDelay(pdMS_TO_TICKS(200));

  int srv = lwip_socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if(srv < 0) {
    usb_debugf("jtaglog server: socket() failed");
    vTaskDelete(NULL);
    return;
  }

  int opt = 1;
  lwip_setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));

  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = INADDR_ANY;
  addr.sin_port = PP_HTONS(JTAGLOG_SERVER_PORT);

  if(lwip_bind(srv, (struct sockaddr*)&addr, sizeof(addr)) < 0) {
    usb_debugf("jtaglog server: bind() failed");
    lwip_close(srv);
    vTaskDelete(NULL);
    return;
  }
  lwip_listen(srv, 1);
  usb_debugf("jtaglog server: listening on port %d", JTAGLOG_SERVER_PORT);

  while(1) {
    int cli = lwip_accept(srv, NULL, NULL);
    if(cli < 0) continue;

    // a peer that vanishes without closing (port scan, killed nc) stops
    // ACKing; once its window fills an untimed lwip_write() blocks this
    // task forever and this unauthenticated debug server is wedged
    // until reboot - same pattern telnetd.c already uses
    struct timeval stv = { .tv_sec = 3, .tv_usec = 0 };
    lwip_setsockopt(cli, SOL_SOCKET, SO_SNDTIMEO, &stv, sizeof(stv));
    int ka_one = 1, ka_idle = 10, ka_intvl = 5, ka_cnt = 3;
    lwip_setsockopt(cli, SOL_SOCKET, SO_KEEPALIVE, &ka_one, sizeof(ka_one));
    lwip_setsockopt(cli, IPPROTO_TCP, TCP_KEEPIDLE, &ka_idle, sizeof(ka_idle));
    lwip_setsockopt(cli, IPPROTO_TCP, TCP_KEEPINTVL, &ka_intvl, sizeof(ka_intvl));
    lwip_setsockopt(cli, IPPROTO_TCP, TCP_KEEPCNT, &ka_cnt, sizeof(ka_cnt));

    const char *log = gowin_get_jtag_log();
    if(log && log[0])
      lwip_write(cli, log, strlen(log));
    else {
      const char *msg = "no jtag log since last power cycle\n";
      lwip_write(cli, msg, strlen(msg));
    }
    lwip_close(cli);
  }
}

// Lets a dev machine remotely drop this board into the UF2
// bootloader over the network, the same thing the OSD's "Reboot to
// BOOTSEL" entry does, but without needing a keyboard physically
// attached - e.g. for an agent iterating on firmware builds
// unattended. Same debug-only gating and unauthenticated-TCP caveat
// as the servers above; the magic string is just to stop a stray
// connection (port scan, etc.) from accidentally rebooting the board,
// not real security. The same port also accepts a decimal
// MENU_EVENT_* code to drive the OSD remotely (see below); that has
// no magic string at all.
#define BOOTSEL_SERVER_PORT 6669
#define BOOTSEL_MAGIC "REBOOT-TO-BOOTSEL\n"

static void sector_line(char *line, size_t cap, const char *what, const sdc_times_t *t) {
  unsigned long n = t->sectors ? t->sectors : 1;
  snprintf(line, cap, "%s: %lu sectors; each waiting for the core %lu us, for the card "
           "%lu us, bytes between Pico and FPGA %lu us\n", what,
           (unsigned long)t->sectors, (unsigned long)(t->free_us / n),
           (unsigned long)(t->card_us / n), (unsigned long)(t->move_us / n));
}

static void start_report(int cli) {
  char line[80];
  for(unsigned i = 0; i < boot_noted; i++) {
    snprintf(line, sizeof(line), "start: %lu.%02lu s %s\n",
             (unsigned long)(boot_notes[i].ms / 1000),
             (unsigned long)(boot_notes[i].ms % 1000 / 10), boot_notes[i].text);
    lwip_write(cli, line, strlen(line));
  }
}

// each task's stack: how much of it has never been used, for sizing them
static void stack_report(int cli) {
  static char line[64];
  if(overflowed.magic == OVERFLOW_MAGIC) {
    snprintf(line, sizeof(line), "STACK RAN OUT since power on: %.*s\n",
             (int)sizeof(overflowed.name), overflowed.name);
    lwip_write(cli, line, strlen(line));
  }
  UBaseType_t room = uxTaskGetNumberOfTasks() + 4;
  TaskStatus_t *task = pvPortMalloc(room * sizeof(TaskStatus_t));
  if(!task) return;
  UBaseType_t n = uxTaskGetSystemState(task, room, NULL);
  for(UBaseType_t i = 0; i < n; i++) {
    snprintf(line, sizeof(line), "stack: %s, %u bytes never used\n", task[i].pcTaskName,
             (unsigned)(task[i].usStackHighWaterMark * sizeof(StackType_t)));
    lwip_write(cli, line, strlen(line));
  }
  vPortFree(task);
}

// the last downloads and what memory is left, as text
static void download_report(int cli) {
  static char line[448];
  extern char __end__, __HeapLimit;
  struct mallinfo m = mallinfo();
  snprintf(line, sizeof(line),
           "memory: tasks %u free (least %u) of %u; C %u used of %u. card: %u write "
           "failures, %u sectors recovered, %u read differently, %u not as written. "
           "power saving %s during downloads; gzip %s\n",
           (unsigned)xPortGetFreeHeapSize(), (unsigned)xPortGetMinimumEverFreeHeapSize(),
           (unsigned)configTOTAL_HEAP_SIZE, (unsigned)m.uordblks,
           (unsigned)(&__HeapLimit - &__end__), sdc_write_failures, sdc_write_recovered,
           sdc_read_differed, sdc_write_differed,
           download_awake_wanted ? "off" : "on", download_gzip_wanted ? "accepted" : "not accepted");
  lwip_write(cli, line, strlen(line));
  stack_report(cli);
  start_report(cli);
#ifdef MENU_MUSIC
  for(int i = 0; menu_music_report(i, line, sizeof(line)); i++)
    lwip_write(cli, line, strlen(line));
#endif
  snprintf(line, sizeof(line), "sector data link: %u Hz, read pause %u\n",
           mcu_hw_spi_data_hz, mcu_hw_spi_read_gap);
  lwip_write(cli, line, strlen(line));
  sdc_trouble_report(line, sizeof(line));
  lwip_write(cli, line, strlen(line));
  // where the sectors' time has gone: microseconds each, on average
  sector_line(line, sizeof(line), "card reads", &sdc_read_times);
  lwip_write(cli, line, strlen(line));
  sector_line(line, sizeof(line), "card writes", &sdc_write_times);
  lwip_write(cli, line, strlen(line));
#ifdef MCU_HW_SPI_BULK
  {
    const sdc_bulk_stats_t *b = &sdc_bulk_stats;
    snprintf(line, sizeof(line), "DMA %s%s. runs %s: written %lu of %lu sectors in %lu ms, zeros "
             "%lu of %lu in %lu ms, read %lu of %lu in %lu ms; %lu failed, %u CRC errors "
             "reading; DMA late %u; writing task stack never used %lu words\n",
             mcu_hw_dma_wanted ? "on" : "off", trial_on ? " (on trial)" : "",
             sdc_bulk_wanted ? "on" : "off",
             (unsigned long)b->runs_written, (unsigned long)b->sectors_written,
             (unsigned long)(b->write_us / 1000), (unsigned long)b->runs_filled,
             (unsigned long)b->sectors_filled, (unsigned long)(b->fill_us / 1000),
             (unsigned long)b->runs_read, (unsigned long)b->sectors_read,
             (unsigned long)(b->read_us / 1000), (unsigned long)b->failed,
             b->card_crc_errors, mcu_hw_spi_dma_late,
             (unsigned long)mcu_hw_pipe_stack_least);
    lwip_write(cli, line, strlen(line));
  }
#endif
  ftpd_sent_t sent = ftpd_last_sent;
  if(sent.total_us) {
    snprintf(line, sizeof(line), "last FTP send: %lu B in %lu ms (%lu KB/s): card %lu ms, "
             "network %lu ms\n", (unsigned long)sent.bytes,
             (unsigned long)(sent.total_us / 1000),
             (unsigned long)((uint64_t)sent.bytes * 1000 / sent.total_us),
             (unsigned long)(sent.card_us / 1000), (unsigned long)(sent.net_us / 1000));
    lwip_write(cli, line, strlen(line));
    sector_line(line, sizeof(line), "  its sector reads", &sent.sectors);
    lwip_write(cli, line, strlen(line));
  }
  int i;
  for(i = 0; dl_line(i, line, sizeof(line) - 1); i++) {
    strcat(line, "\n");
    lwip_write(cli, line, strlen(line));
  }
  if(!i) lwip_write(cli, "no downloads since the start\n", 29);
}

// SPITEST hz gap n   read n sectors both ways and compare (nothing is written)
// SPIWTEST hz n      write n sectors of a scratch file fast, read them back slowly
// SPI hz gap         use these from now on, until the next restart
static void spi_command(int cli, char *text) {
  static char said[200];
  char *at = strchr(text, ' ');
  unsigned long hz = at ? strtoul(at, &at, 10) : 0;
  unsigned long second = at ? strtoul(at, &at, 10) : 0;
  unsigned long third = at ? strtoul(at, &at, 10) : 0;
  sdc_spi_result_t r = {0};
  if(hz < 1000000 || hz > 30000000)
    snprintf(said, sizeof(said), "ERR: clock 1000000..30000000\n");
  else if(!strncmp(text, "SPITEST ", 8) && second <= 2000 && third && third <= 20000) {
    sdc_spi_test((unsigned)hz, (unsigned)second, (unsigned)third, false, &r);
    snprintf(said, sizeof(said), "read %lu Hz gap %lu: %u sectors, %u different, %u failed; "
             "%u us each, %u as before\n", hz, second, r.sectors, r.different, r.failed,
             r.test_us, r.plain_us);
  } else if(!strncmp(text, "SPIWTEST ", 9) && second && second <= 20000) {
    sdc_spi_test((unsigned)hz, 0, (unsigned)second, true, &r);
    snprintf(said, sizeof(said), "write %lu Hz: %u sectors, %u different, %u failed; "
             "%u us each\n", hz, r.sectors, r.different, r.failed, r.test_us);
  } else if(!strncmp(text, "SPI ", 4) && second <= 2000) {
    sdc_lock();
    spi_by_hand = true;
    mcu_hw_spi_data_hz = (unsigned)hz;
    mcu_hw_spi_read_gap = (unsigned)second;
    sdc_unlock();
    snprintf(said, sizeof(said), "OK, sector data at %lu Hz, read gap %lu\n", hz, second);
  } else
    snprintf(said, sizeof(said), "ERR: SPI hz gap | SPITEST hz gap n | SPIWTEST hz n\n");
  lwip_write(cli, said, strlen(said));
}

#ifdef MCU_HW_SPI_BULK
// ---- the faster ways of moving sectors, switched on --------------------------
// DMA for a sector's bytes ("DMA 1") and runs of sectors with a writing task
// ("BULK 1") are off at every start, so that a fault in them cannot keep the
// machine from starting. "FAST 1" is both. Switched on from the command port they
// are on trial: a watchdog restarts the machine, with them off again, if it stops
// dead, or the link to the FPGA or the card is held for a minute or more.
#define GUARD_TRIAL_MS 8000
static bool usb_load_watchdog;          // defined further down
static TimerHandle_t trial_timer;
static TickType_t trial_spi, trial_card;
static unsigned trial_spi_seen, trial_card_seen;

// Something that is given back all the time is stuck only if it is held now and
// has not been given back since the last look.
static void trial_tick(__attribute__((unused)) TimerHandle_t timer) {
  if(!trial_on) return;
  TickType_t now = xTaskGetTickCount();
  unsigned s = spi_releases, c = sdc_unlocks();
  bool spi_free = xSemaphoreTake(sem, 0) == pdTRUE;
  if(spi_free) xSemaphoreGive(sem);
  if(spi_free || s != trial_spi_seen) trial_spi = now;
  bool card_moved = c != trial_card_seen;
  if(!card_moved && sdc_try_lock()) {
    sdc_unlock();
    card_moved = true;
    c = sdc_unlocks();
  }
  if(card_moved) trial_card = now;
  trial_spi_seen = s;
  trial_card_seen = c;
  // a core load keeps its own watch (mcu_hw_guard()); it ends by switching the
  // watchdog off, and the next tick switches it on again
  if(usb_load_watchdog) return;
  if(now - trial_spi < pdMS_TO_TICKS(60000) && now - trial_card < pdMS_TO_TICKS(90000))
    watchdog_enable(GUARD_TRIAL_MS, false);
}

static bool trial_start(void) {
  if(!trial_timer)
    trial_timer = xTimerCreate("trial", pdMS_TO_TICKS(500), pdTRUE, NULL, trial_tick);
  if(!trial_timer || xTimerStart(trial_timer, 100) != pdPASS) return false;
  trial_spi = trial_card = xTaskGetTickCount();
  trial_on = true;
  return true;
}

static void trial_stop(void) {
  trial_on = false;
  if(trial_timer) xTimerStop(trial_timer, 100);
  if(!usb_load_watchdog) watchdog_disable();
}

// "DMA 0|1", "BULK 0|1", "FAST 0|1"
static void fast_command(int cli, const char *text) {
  bool dma = !strncmp(text, "DMA ", 4), bulk = !strncmp(text, "BULK ", 5);
  const char *at = strchr(text, ' ');
  const char *said = "ERR: DMA 0|1 | BULK 0|1 | FAST 0|1\n";
  if(at && (at[1] == '0' || at[1] == '1')) {
    bool on = at[1] == '1';
    bool want_dma = dma ? on : bulk ? mcu_hw_dma_wanted : on;
    bool want_bulk = bulk ? on : dma ? sdc_bulk_wanted : on;
    // watched before anything is switched on
    if((want_dma || want_bulk) && !trial_on && !trial_start())
      said = "ERR: no watchdog timer: nothing switched on\n";
    else {
      sdc_lock();                       // not in the middle of a sector
      mcu_hw_dma_wanted = want_dma;
      if(want_dma || want_bulk) sdc_check_lone = true;  // until the next start
      sdc_bulk_wanted = want_bulk;
      sdc_unlock();
      if(!want_dma && !want_bulk) trial_stop();
      said = want_dma ? want_bulk ? "OK, DMA on, runs on\n" : "OK, DMA on, runs off\n"
                      : want_bulk ? "OK, DMA off, runs on\n" : "OK, DMA off, runs off\n";
    }
  }
  lwip_write(cli, said, strlen(said));
}

#ifdef FAST_AUTO
// a build that has them on by itself, half a minute after the command port is
// there: should they stop the machine, there is that long to ask it for the
// update mode after the next start
static void fast_auto(__attribute__((unused)) TimerHandle_t timer) {
  mcu_hw_dma_wanted = true;
  sdc_bulk_wanted = true;
}
#endif
#endif

// "RAWREAD sector count": the card's sectors as they are, for checking the
// card's file system from another machine. Answers "OK sector count\n" and then
// the bytes; stops short if a sector cannot be read. Nothing is written.
static void rawread_command(int cli, const char *text) {
  static uint8_t sector[512];
  char *end;
  unsigned long first = strtoul(text + 8, &end, 10);
  unsigned long count = strtoul(end, &end, 10);
  char said[48];
  if(!count || count > 32768 || !mcu_hw_core_link_up()) {
    lwip_write(cli, "ERR: RAWREAD sector 1..32768\n", 29);
    return;
  }
  snprintf(said, sizeof(said), "OK %lu %lu\n", first, count);
  lwip_write(cli, said, strlen(said));
  for(unsigned long i = 0; i < count; i++) {
    sdc_lock();
    int failed = sdc_read_sector(first + i, sector);
    sdc_unlock();
    if(failed) return;
    for(size_t at = 0; at < sizeof(sector); ) {
      int n = lwip_write(cli, sector + at, sizeof(sector) - at);
      if(n <= 0) return;
      at += (size_t)n;
    }
  }
}

#ifdef MCU_HW_SPI_BULK
// ---- DMATEST: reading a sector's bytes by DMA, against slow reads ------------
// Only in a build that holds every card write. "old" does what builds 22 to 25
// did: one channel for sending, changed between the SPI's request line and a
// pacing timer. "new" gives each its own channel, whose request line never
// changes, and clears the channel's count of requests only once the line is set
// and the timer stands still. Before each read comes a transfer paced by the
// SPI, with the FPGA not selected, as a sector write would leave things.
#include "hardware/structs/dma.h"
static struct {
  int shared, reading, writing, rx, timer;
  bool old, ram, high, poll;   // zero byte in RAM; DMA's high priority; no DMA at all
  bool chain;
  uint pace, gap;
  char seen[120];
  uint credits_read_most, credits_write_most, credits_read_last;
  uint late_read, late_write;
  uint32_t read_us_least, read_us_most;
} dt = { -1, -1, -1, -1, -1 };

static bool dmatest_move(int tx, int n, uint8_t *into, bool paced, uint *credits, uint32_t *took) {
  static const uint8_t zero_in_flash;
  static uint8_t zero_in_ram;           // not const, so not in flash
  static uint8_t sink;
  spi_hw_t *hw = spi_get_hw(SPI_BUS);
  while(spi_is_busy(SPI_BUS)) tight_loop_contents();
  while(spi_is_readable(SPI_BUS)) (void)hw->dr;
  hw->icr = SPI_SSPICR_RORIC_BITS;

  dma_channel_config r = dma_channel_get_default_config((uint)dt.rx);
  channel_config_set_transfer_data_size(&r, DMA_SIZE_8);
  channel_config_set_read_increment(&r, false);
  channel_config_set_write_increment(&r, into != NULL);
  channel_config_set_dreq(&r, spi_get_dreq(SPI_BUS, false));
  channel_config_set_high_priority(&r, dt.high);
  dma_channel_configure((uint)dt.rx, &r, into ? into : &sink, &hw->dr, (uint)n, false);

  dma_channel_config t = dma_channel_get_default_config((uint)tx);
  channel_config_set_transfer_data_size(&t, DMA_SIZE_8);
  channel_config_set_read_increment(&t, false);
  channel_config_set_write_increment(&t, false);
  if(paced) {
    dma_timer_set_fraction((uint)dt.timer, 0, 1);
    if(dt.old) dma_debug_hw->ch[tx].dbg_ctdreq = 0;       // before the line is set
    channel_config_set_dreq(&t, dma_get_timer_dreq((uint)dt.timer));
  } else
    channel_config_set_dreq(&t, spi_get_dreq(SPI_BUS, true));
  channel_config_set_high_priority(&t, dt.high);
  dma_channel_configure((uint)tx, &t, &hw->dr, dt.ram ? &zero_in_ram : &zero_in_flash, (uint)n, false);
  if(paced && !dt.old) dma_debug_hw->ch[tx].dbg_ctdreq = 0;
  busy_wait_us_32(1);
  *credits = dma_debug_hw->ch[tx].dbg_ctdreq;

  uint32_t began = time_us_32();
  dma_start_channel_mask((1u << dt.rx) | (1u << tx));
  if(paced) dma_timer_set_fraction((uint)dt.timer, 1, (uint16_t)dt.pace);
  while(dma_channel_is_busy((uint)dt.rx) && time_us_32() - began < 5000)
    tight_loop_contents();
  *took = time_us_32() - began;
  bool done = !dma_channel_is_busy((uint)dt.rx);
  if(!done) {
    dma_channel_abort((uint)tx);
    dma_channel_abort((uint)dt.rx);
  }
  while(spi_is_busy(SPI_BUS)) tight_loop_contents();
  while(spi_is_readable(SPI_BUS)) (void)hw->dr;
  hw->icr = SPI_SSPICR_RORIC_BITS;
  return done;
}

static bool dmatest_read(uint8_t *into) {
  if(dt.poll) return mcu_hw_spi_read(into, 512);        // the control
  if(dt.chain) {
    uint32_t took;
    uint32_t began = time_us_32();
    bool done = spi_chain_ready() && spi_read_chain(into, 512, dt.gap);
    took = time_us_32() - began;
    if(!done) dt.late_read++;
    if(took < dt.read_us_least) dt.read_us_least = took;
    if(took > dt.read_us_most) dt.read_us_most = took;
    return done;
  }
  uint credits;
  uint32_t took;
  bool done = dmatest_move(dt.old ? dt.shared : dt.reading, 512, into, true, &credits, &took);
  dt.credits_read_last = credits;
  if(credits > dt.credits_read_most) dt.credits_read_most = credits;
  if(!done) dt.late_read++;
  if(took < dt.read_us_least) dt.read_us_least = took;
  if(took > dt.read_us_most) dt.read_us_most = took;
  return done;
}

static void dmatest_send(void) {
  uint credits;
  uint32_t took;
  mcu_hw_spi_begin();
  gpio_put(SPI_CSN_PIN, 1);             // nobody listens
  mcu_hw_spi_data(1);
  if(!dmatest_move(dt.old ? dt.shared : dt.writing, 512, NULL, false, &credits, &took))
    dt.late_write++;
  mcu_hw_spi_data(0);
  mcu_hw_spi_end();
  if(credits > dt.credits_write_most) dt.credits_write_most = credits;
}

// "DMATEST old|new gap first count"
static void dmatest_command(int cli, const char *text) {
  static uint8_t slow[512], fast[512];
  static char said[520];
  static const char *const ways[] = { "old", "new", "ram", "high", "poll", "chain" };
  int way = -1;
  const char *at = text + 8;
  for(int w = 0; w < 6; w++)
    if(!strncmp(at, ways[w], strlen(ways[w])) && at[strlen(ways[w])] == ' ') way = w;
  char *end;
  unsigned long gap = way < 0 ? 0 : strtoul(at + strlen(ways[way]), &end, 10);
  if(way < 0) end = (char *)at;
  unsigned long first = strtoul(end, &end, 10);
  unsigned long count = strtoul(end, &end, 10);
  if(!sdc_writes_held || mcu_hw_spi_data_hz == MCU_HW_SPI_HZ || way < 0 ||
     gap > 2000 || !count || count > 20000) {
    snprintf(said, sizeof(said), "ERR: DMATEST old|new|ram|high|poll|chain gap first count (writes held, menu core only)\n");
    lwip_write(cli, said, strlen(said));
    return;
  }
  if(dt.rx < 0) {
    dt.shared = spi_dma_channel();
    dt.reading = spi_dma_channel();
    dt.writing = spi_dma_channel();
    dt.timer = dma_claim_unused_timer(false);
    int rx = spi_dma_channel();
    if(dt.shared < 0 || dt.reading < 0 || dt.writing < 0 || dt.timer < 0 || rx < 0) {
      lwip_write(cli, "ERR: no DMA channels\n", 21);
      return;
    }
    dt.rx = rx;
  }
  dt.old = way == 0;
  dt.ram = way == 2 || way == 3;
  dt.high = way == 3;
  dt.poll = way == 4;
  dt.chain = way == 5;
  dt.gap = gap ? (uint)gap : 1;
  dt.seen[0] = 0;
  unsigned shown = 0;
  uint32_t clock = clock_get_hz(clk_peri);
  mcu_hw_spi_data(1);
  uint32_t baud = spi_get_baudrate(SPI_BUS);
  mcu_hw_spi_data(0);
  uint32_t byte = (8 * clock + baud - 1) / baud;
  dt.pace = byte + (uint)gap;
  dt.credits_read_most = dt.credits_write_most = dt.late_read = dt.late_write = 0;
  dt.read_us_least = ~0u; dt.read_us_most = 0;
  unsigned done = 0, different = 0, failed = 0, wrong_bytes = 0;
  int first_least = 512, first_most = -1, last_most = -1;
  for(unsigned long i = 0; i < count && different + failed < 200; i++) {
    sdc_lock();
    int trouble = sdc_read_slowly(first + i, slow);
    if(!trouble) {
      dmatest_send();
      sdc_data_hook = dmatest_read;
      trouble = sdc_read_sector(first + i, fast);
      sdc_data_hook = NULL;
    }
    sdc_unlock();
    done++;
    if(trouble) { failed++; continue; }
    int from = -1, to = -1;
    for(int k = 0; k < 512; k++)
      if(slow[k] != fast[k]) {
        if(from < 0) from = k;
        to = k; wrong_bytes++;
        if(shown < 5 && strlen(dt.seen) < sizeof(dt.seen) - 24) {
          // where: wanted>got (the byte wanted before, and after)
          shown++;
          snprintf(dt.seen + strlen(dt.seen), 24, " %d:%02x>%02x(%02x,%02x)", k, slow[k], fast[k],
                   k ? slow[k - 1] : 0, k < 511 ? slow[k + 1] : 0);
        }
      }
    if(from >= 0) {
      different++;
      if(from < first_least) first_least = from;
      if(from > first_most) first_most = from;
      if(to > last_most) last_most = to;
    }
    if(!(i % 64)) vTaskDelay(1);
  }
  snprintf(said, sizeof(said),
           "%s gap %lu (%u cycles a byte, %lu Hz): %u sectors, %u different (%u bytes; first wrong "
           "byte %d..%d, last %d), %u failed; requests owed before a read %u, before a send %u; "
           "late reads %u sends %u; a read took %lu..%lu us;%s\n",
           ways[way], gap, dt.pace, (unsigned long)baud, done, different, wrong_bytes,
           different ? first_least : -1, first_most, last_most, failed, dt.credits_read_most,
           dt.credits_write_most, dt.late_read, dt.late_write,
           (unsigned long)dt.read_us_least, (unsigned long)dt.read_us_most, dt.seen);
  lwip_write(cli, said, strlen(said));
}
#endif

static void bootsel_server_task(__attribute__((unused)) void *parms) {
  while(!(network_status & NETWORK_STATUS_HAS_ADDR))
    vTaskDelay(pdMS_TO_TICKS(200));

  int srv = lwip_socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if(srv < 0) { vTaskDelete(NULL); return; }

  int opt = 1;
  lwip_setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));

  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = INADDR_ANY;
  addr.sin_port = PP_HTONS(BOOTSEL_SERVER_PORT);

  if(lwip_bind(srv, (struct sockaddr*)&addr, sizeof(addr)) < 0) {
    lwip_close(srv);
    vTaskDelete(NULL);
    return;
  }
  lwip_listen(srv, 1);
  usb_debugf("bootsel server: listening on port %d", BOOTSEL_SERVER_PORT);
#if defined(MCU_HW_SPI_BULK) && defined(FAST_AUTO)
  TimerHandle_t later = xTimerCreate("fast", pdMS_TO_TICKS(30000), pdFALSE, NULL, fast_auto);
  if(later) xTimerStart(later, 100);
#endif

  while(1) {
    int cli = lwip_accept(srv, NULL, NULL);
    if(cli < 0) continue;

    // bounded read so a connection that never sends anything can't
    // wedge this task forever
    struct timeval rtv = { .tv_sec = 2, .tv_usec = 0 };
    lwip_setsockopt(cli, SOL_SOCKET, SO_RCVTIMEO, &rtv, sizeof(rtv));

    static char buf[256];             // only this task: for DLTEST's address
    int n = lwip_read(cli, buf, sizeof(buf) - 1);
    if(n > 0) {
      buf[n] = '\0';
      if(!strncmp(buf, BOOTSEL_MAGIC, strlen(BOOTSEL_MAGIC))) {
        const char *ok = "OK, rebooting to BOOTSEL\n";
        lwip_write(cli, ok, strlen(ok));
        lwip_close(cli);
        mcu_hw_reboot_bootsel(); // never returns
      } else if(!strncmp(buf, "DLSTATS", 7)) {
        download_report(cli);
      } else if(!strncmp(buf, "WRITES ", 7) && (buf[7] == '0' || buf[7] == '1')) {
        sdc_writes_held = buf[7] == '0';
        const char *said = sdc_writes_held ? "OK card writes held\n" : "OK card writes allowed\n";
        lwip_write(cli, said, strlen(said));
#ifdef MCU_HW_SPI_BULK
      } else if(!strncmp(buf, "RUNTEST ", 8)) {
        // "RUNTEST first count": reads only
        static char said[200];
        char *end;
        unsigned long first = strtoul(buf + 8, &end, 10);
        unsigned long count = strtoul(end, &end, 10);
        if(count >= 2 && count <= 20000)
          sdc_run_test(first, (unsigned)count, said, sizeof(said));
        else
          snprintf(said, sizeof(said), "ERR: RUNTEST first 2..20000\n");
        lwip_write(cli, said, strlen(said));
#endif
#ifdef MCU_HW_SPI_BULK
      } else if(!strncmp(buf, "DMATEST ", 8)) {
        dmatest_command(cli, buf);
#endif
      } else if(!strncmp(buf, "RAWREAD ", 8)) {
        rawread_command(cli, buf);
      } else if(!strncmp(buf, "SPI", 3)) {
        spi_command(cli, buf);
#ifdef MCU_HW_SPI_BULK
      } else if(!strncmp(buf, "BULK ", 5) || !strncmp(buf, "DMA ", 4) ||
                !strncmp(buf, "FAST ", 5)) {
        fast_command(cli, buf);
#endif
#ifdef MCU_HW_SPI_BULK
      } else if(!strncmp(buf, "DLTEST ", 7)) {
        buf[strcspn(buf, "\r\n")] = 0;
        const char *said = menu_download_test(buf + 7) ?
          "OK, downloading to /library/_dltest.bin: see DLSTATS\n" :
          "ERR: not now (menu core only, one at a time, an http address)\n";
        lwip_write(cli, said, strlen(said));
#endif
      } else if(!strncmp(buf, "DLZ ", 4) && (buf[4] == '0' || buf[4] == '1')) {
        download_gzip_wanted = buf[4] == '1';
        const char *said = download_gzip_wanted ?
          "OK, gzip accepted\n" : "OK, gzip not accepted\n";
        lwip_write(cli, said, strlen(said));
      } else if(!strncmp(buf, "DLPM ", 5) && (buf[5] == '0' || buf[5] == '1')) {
        download_awake_wanted = buf[5] == '1';
        const char *said = download_awake_wanted ?
          "OK, power saving off during downloads\n" : "OK, power saving left on\n";
        lwip_write(cli, said, strlen(said));
#ifdef USE_USB_JTAG
      } else if(!strncmp(buf, "BENCH ", 6)) {
        // Timed test load of a500.bin into SRAM with n (1..16) bulk
        // packets per USB frame; the time and USB counters end up in
        // the JTAG log on port 6666. The menu task does the load, so
        // no new task or stack is needed here.
        unsigned long packets = strtoul(buf + 6, NULL, 10);
        const char *resp = "ERR: BENCH needs 0..16\n";
        // 0 loads nothing: it empties the FPGA to test the recovery path
        if(packets <= 16 && buf[6] >= '0' && buf[6] <= '9') {
          usb_jtag_burst_setting = (uint8_t)packets;
          menu_notify(MENU_EVENT_BENCH_LOAD);
          resp = "OK, loading\n";
        }
        lwip_write(cli, resp, strlen(resp));
#endif
      } else {
        // 2026-11-24: a plain decimal MENU_EVENT_* code (menu.h) -
        // forwards into the exact same queue real OSD input already
        // uses (menu_notify(), one xQueueSendToBackFromISR() call),
        // letting the already-running, already-correctly-sized
        // menu_task do the real work. Reuses THIS socket rather than
        // opening a new listening port: three different designs for a
        // separate always-on listener (direct action call at 1024
        // words, same at 4096 words, and this same forwarding-only
        // approach on its own port) all reliably broke WiFi on real
        // hardware, identically, regardless of what the task itself
        // did - the common factor across all three failures was
        // opening a THIRD listening socket, not any particular
        // implementation. This port's listener already existed and
        // is already proven stable over many hours of real use
        // tonight, so piggybacking on it sidesteps the problem
        // entirely rather than trying to out-guess it a fourth time.
        char *end;
        unsigned long code = strtoul(buf, &end, 10);
        const char *resp;
        if(end != buf) {
          menu_notify(code);
          resp = "OK\n";
        } else
          resp = "ERR: not a number or REBOOT-TO-BOOTSEL\n";
        lwip_write(cli, resp, strlen(resp));
      }
    }
    lwip_close(cli);
  }
}

// Minimal interactive raw JTAG console over TCP, independent of
// jtag_open()/jtag_identify() - lets us manually toggle TMS/TDI, pulse
// TCK and read TDO bit by bit, to check basic signal continuity
// without trusting the higher-level protocol code at all.
#define JTAGRAW_SERVER_PORT 6667

// not under USE_USB_JTAG: this bit-bangs the external GPIO JTAG pins
// directly, but those aren't wired to anything in that config (JTAG
// goes over the Tang Nano's own USB bridge instead) - bit-banging
// unused/floating pins would just give meaningless results
#if !defined(USE_USB_JTAG)
static void jtagraw_pins_setup(void) {
  gpio_init(PIN_JTAG_TCK); gpio_set_dir(PIN_JTAG_TCK, GPIO_OUT); gpio_put(PIN_JTAG_TCK, 0);
  gpio_init(PIN_JTAG_TDI); gpio_set_dir(PIN_JTAG_TDI, GPIO_OUT); gpio_put(PIN_JTAG_TDI, 0);
  gpio_init(PIN_JTAG_TMS); gpio_set_dir(PIN_JTAG_TMS, GPIO_OUT); gpio_put(PIN_JTAG_TMS, 1);
  gpio_init(PIN_JTAG_TDO); gpio_set_dir(PIN_JTAG_TDO, GPIO_IN);
}

static void jtagraw_server_task(__attribute__((unused)) void *parms) {
  while(!(network_status & NETWORK_STATUS_HAS_ADDR))
    vTaskDelay(pdMS_TO_TICKS(200));

  int srv = lwip_socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if(srv < 0) { vTaskDelete(NULL); return; }

  int opt = 1;
  lwip_setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));

  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = INADDR_ANY;
  addr.sin_port = PP_HTONS(JTAGRAW_SERVER_PORT);

  if(lwip_bind(srv, (struct sockaddr*)&addr, sizeof(addr)) < 0) {
    lwip_close(srv);
    vTaskDelete(NULL);
    return;
  }
  lwip_listen(srv, 1);
  usb_debugf("jtagraw server: listening on port %d", JTAGRAW_SERVER_PORT);

  bool pins_ready = false;

  while(1) {
    int cli = lwip_accept(srv, NULL, NULL);
    if(cli < 0) continue;

    // see the matching comment in jtaglog_server_task(): without this,
    // a peer that connects and never reads/writes anything wedges this
    // single-session task forever. Keepalive also reaps a truly idle
    // connection (one that never triggers SO_SNDTIMEO because nothing
    // is ever sent to it), which unblocks the lwip_read() below too
    // once the stack sees the connection as dead.
    struct timeval stv = { .tv_sec = 3, .tv_usec = 0 };
    lwip_setsockopt(cli, SOL_SOCKET, SO_SNDTIMEO, &stv, sizeof(stv));
    int ka_one = 1, ka_idle = 10, ka_intvl = 5, ka_cnt = 3;
    lwip_setsockopt(cli, SOL_SOCKET, SO_KEEPALIVE, &ka_one, sizeof(ka_one));
    lwip_setsockopt(cli, IPPROTO_TCP, TCP_KEEPIDLE, &ka_idle, sizeof(ka_idle));
    lwip_setsockopt(cli, IPPROTO_TCP, TCP_KEEPINTVL, &ka_intvl, sizeof(ka_intvl));
    lwip_setsockopt(cli, IPPROTO_TCP, TCP_KEEPCNT, &ka_cnt, sizeof(ka_cnt));

    const char *banner = "jtag raw test: init, tms0, tms1, tdi0, tdi1, clk, reset, idcode, status, quit\n";
    lwip_write(cli, banner, strlen(banner));

    char buf[64];
    int n;
    int tms = 1, tdi = 0;
    while((n = lwip_read(cli, buf, sizeof(buf)-1)) > 0) {
      buf[n] = 0;
      while(n > 0 && (buf[n-1] == '\n' || buf[n-1] == '\r')) buf[--n] = 0;

      char resp[128];
      if(!strcmp(buf, "init")) {
        jtagraw_pins_setup();
        pins_ready = true;
        snprintf(resp, sizeof(resp), "ok pins ready, tdo=%d\n", gpio_get(PIN_JTAG_TDO));
      } else if(!pins_ready) {
        snprintf(resp, sizeof(resp), "error: send 'init' first\n");
      } else if(!strcmp(buf, "tms0")) {
        tms = 0; gpio_put(PIN_JTAG_TMS, 0);
        snprintf(resp, sizeof(resp), "ok tms=0\n");
      } else if(!strcmp(buf, "tms1")) {
        tms = 1; gpio_put(PIN_JTAG_TMS, 1);
        snprintf(resp, sizeof(resp), "ok tms=1\n");
      } else if(!strcmp(buf, "tdi0")) {
        tdi = 0; gpio_put(PIN_JTAG_TDI, 0);
        snprintf(resp, sizeof(resp), "ok tdi=0\n");
      } else if(!strcmp(buf, "tdi1")) {
        tdi = 1; gpio_put(PIN_JTAG_TDI, 1);
        snprintf(resp, sizeof(resp), "ok tdi=1\n");
      } else if(!strcmp(buf, "clk")) {
        gpio_put(PIN_JTAG_TCK, 1);
        busy_wait_us(2);
        int tdo_hi = gpio_get(PIN_JTAG_TDO);
        gpio_put(PIN_JTAG_TCK, 0);
        busy_wait_us(2);
        int tdo_lo = gpio_get(PIN_JTAG_TDO);
        snprintf(resp, sizeof(resp), "ok clk tms=%d tdi=%d tdo_hi=%d tdo_lo=%d\n", tms, tdi, tdo_hi, tdo_lo);
      } else if(!strcmp(buf, "reset")) {
        tms = 1; gpio_put(PIN_JTAG_TMS, 1);
        for(int i = 0; i < 6; i++) {
          gpio_put(PIN_JTAG_TCK, 1); busy_wait_us(2);
          gpio_put(PIN_JTAG_TCK, 0); busy_wait_us(2);
        }
        snprintf(resp, sizeof(resp), "ok reset (6 clocks, tms=1), tdo=%d\n", gpio_get(PIN_JTAG_TDO));
      } else if(!strcmp(buf, "idcode")) {
        // hand-rolled, independent of jtag_identify(): TMS=1 x6 (reset),
        // TMS=0 x1 then TMS=0 while clocking 32 bits out with TDI=1,
        // sampling TDO LSB first - should land in Shift-DR right after
        // reset since IDCODE is the TAP's default instruction
        gpio_put(PIN_JTAG_TMS, 1);
        for(int i = 0; i < 6; i++) {
          gpio_put(PIN_JTAG_TCK, 1); busy_wait_us(2);
          gpio_put(PIN_JTAG_TCK, 0); busy_wait_us(2);
        }
        // TMS 0,1,0,0: Test-Logic-Reset -> Run-Test/Idle -> Select-DR -> Capture-DR -> Shift-DR
        int tms_seq[] = {0, 1, 0, 0};
        for(int i = 0; i < 4; i++) {
          gpio_put(PIN_JTAG_TMS, tms_seq[i]);
          gpio_put(PIN_JTAG_TCK, 1); busy_wait_us(2);
          gpio_put(PIN_JTAG_TCK, 0); busy_wait_us(2);
        }
        gpio_put(PIN_JTAG_TMS, 0);
        gpio_put(PIN_JTAG_TDI, 1);
        uint32_t idcode = 0;
        for(int i = 0; i < 32; i++) {
          gpio_put(PIN_JTAG_TCK, 1); busy_wait_us(2);
          if(gpio_get(PIN_JTAG_TDO)) idcode |= (1UL << i);
          gpio_put(PIN_JTAG_TCK, 0); busy_wait_us(2);
        }
        snprintf(resp, sizeof(resp), "ok idcode=%08lx\n", (unsigned long)idcode);
      } else if(!strcmp(buf, "status")) {
        snprintf(resp, sizeof(resp), "tms=%d tdi=%d tck=%d tdo=%d\n",
                 gpio_get(PIN_JTAG_TMS), gpio_get(PIN_JTAG_TDI), gpio_get(PIN_JTAG_TCK), gpio_get(PIN_JTAG_TDO));
      } else if(!strcmp(buf, "quit")) {
        snprintf(resp, sizeof(resp), "bye\n");
        lwip_write(cli, resp, strlen(resp));
        break;
      } else {
        snprintf(resp, sizeof(resp), "unknown command\n");
      }
      lwip_write(cli, resp, strlen(resp));
    }
    lwip_close(cli);
  }
}
#endif // !USE_USB_JTAG
#endif // DEBUG_JTAG_NETWORK_TOOLS
#endif
#endif

#ifdef WS2812_PIN
#define WS2812_COLOR 0x40000000  // GRBX: 25% green

static void ws_led_timer(__attribute__((unused)) TimerHandle_t pxTimer) {
  static char state = 0;
  switch(inifile_option_get(INIFILE_OPTION_LED)) {
  case 0:    
    pio_sm_put_blocking(pio0, 0, state?WS2812_COLOR:0);
    break;
  case 1:    
    pio_sm_put_blocking(pio0, 0, WS2812_COLOR);
    break;
  case 2:    
    pio_sm_put_blocking(pio0, 0, 0);
    break;
  }    
  state = !state;
}
#endif

// keep track of one single device only, by now
static int msc_dev_addr = -1;
static volatile bool msc_busy = 0;

static bool disk_io_complete(uint8_t dev_addr, tuh_msc_complete_data_t const * cb_data) {
  // usb_debugf("disk_io_complete(%d)", dev_addr);
  (void) dev_addr; (void) cb_data;
  msc_busy = 0;
  return true;
}

// This should never be called from the USB task itself
void mcu_hw_usb_sector_read(void *buffer, int sector, int count) {
  usb_debugf("mcu_hw_usb_sector_read(%d, %p, %d, %d)", msc_dev_addr, buffer, sector, count);
  if(msc_dev_addr < 0 || msc_busy) return;

  msc_busy = 1;
  if(!tuh_msc_read10(msc_dev_addr, 0, buffer, sector, count, disk_io_complete, 0)) {
    // queuing the transfer itself failed - disk_io_complete() will never
    // fire for this one, so clear the flag ourselves instead of entering
    // the wait loop below and spinning forever (matches a reported
    // upstream hang on this same function, see FPGA-Companion#239: the
    // original code neither checked this return value nor bounded the
    // wait, so a transfer that never gets queued/completed froze the
    // calling task permanently).
    usb_debugf("mcu_hw_usb_sector_read: tuh_msc_read10() failed to queue");
    msc_busy = 0;
    return;
  }

  // wait for transfer to be done. If the pio task is not running, then
  // actively call the usb host task handler. Bounded: a transfer whose
  // completion callback never fires (dropped device, bus glitch) must
  // not hang this task forever - see comment above.
  TickType_t t0 = xTaskGetTickCount();
  while(msc_busy) {
    if(!pio_usb_task_handle)
      tuh_task();
    if((xTaskGetTickCount() - t0) > pdMS_TO_TICKS(3000)) {
      usb_debugf("mcu_hw_usb_sector_read: timed out waiting for completion");
      msc_busy = 0;
      break;
    }
  }
}

bool mcu_hw_usb_msc_present(void) {
  return msc_dev_addr >= 0;
}

// Invoked when a device with MassStorage interface is mounted
void tuh_msc_mount_cb(uint8_t dev_addr) {
  uint16_t vid, pid;
  tuh_vid_pid_get(dev_addr, &vid, &pid);
  usb_debugf("[%04x:%04x][%u] MSC mounted", vid, pid, dev_addr);

  if(msc_dev_addr >= 0) {
    usb_debugf("Skipping additional device");
    return;
  }

  if(tuh_msc_get_block_size(dev_addr, 0) != 512) {
    usb_debugf("Unsupported block size %lu", tuh_msc_get_block_size(dev_addr, 0));
    return;
  }
  
  // Get capacity of device
  usb_debugf("Block count: %lu", tuh_msc_get_block_count(dev_addr, 0));
  msc_dev_addr = dev_addr;

  menu_notify(MENU_EVENT_USB_MOUNTED);
}

// Invoked when a device with MassStorage interface is unmounted
void tuh_msc_umount_cb(uint8_t dev_addr) {
  usb_debugf("[%u] MSC unmounted", dev_addr);

  // mark device as unused
  if(msc_dev_addr == dev_addr) {
    msc_dev_addr = -1;   
    msc_busy = 0;       // a read it was in the middle of will never finish
    menu_notify(MENU_EVENT_USB_UMOUNTED);
  }
}

extern char __StackLimit, __bss_end__;   
uint32_t getTotalHeap(void) {
   return &__StackLimit  - &__bss_end__;
}

uint32_t getFreeHeap(void) {
   struct mallinfo m = mallinfo();
   return getTotalHeap() - m.uordblks;
}

/* ========================================================================= */
/* ======                              JTAG                           ====== */
/* ========================================================================= */

#ifdef ENABLE_JTAG

static bool jtag_is_active = false;

// Enabling any of the following debug mechanisms will disable the use
// of PIO driven HW JTAG on the rp2350 and use software driven JTAG instead.
// #define DEBUG_JTAG    // debug raw JTAG IO
// #define DEBUG_TAP     // set to follow the JTAG state machine

// Enable PIO JTAG whenever running on a RP2350
// TODO: This should be disabled when TAP debugging is wanted
//
// Scoped to MISTLE_BOARD==6 (DEV25K) only: this is the only board
// the PIO JTAG path has actually been built and tested for. It has
// two unbounded DMA-completion busy-waits (see pio_wait_ready() and
// pio_jtag_blocking() in pio_jtag.c, both "while
// (dma_channel_is_busy(...)) tight_loop_contents();" with no
// timeout), so any stall talking to a chip/wiring it wasn't
// validated against hangs the whole companion with no way out.
// MSP20K targets the Tang Nano 20K's GW2AR-18, a different chip
// family than DEV25K's GW3A/GW5A, so auto-enabling this for every
// RP2350 board risked exactly that. Fall back to the standard
// bit-banged GPIO JTAG implementation for MSP20K instead, the same
// one M0S Dock/WS2040ZERO/DEV20K already use successfully with this
// same chip.
#if defined(PICO_RP2350) && (MISTLE_BOARD == 6)
#if defined(DEBUG_JTAG) || defined(DEBUG_TAP)
#warning "Disabling JTAG PIO since JTAG debugging is enabled"
#else
#define USE_PIO_JTAG
#endif
#endif

#ifdef USE_PIO_JTAG
static pio_jtag_inst_t pio_jtag;
static uint32_t pio_jtag_clock_value = 6000000;
#else
// Using the gpio functions directly without any further delay results
// in a max clock rate of about 6Mhz.
#define MCU_HW_JTAG_CLK_HI()   gpio_put(PIN_JTAG_TCK, 1);
#define MCU_HW_JTAG_CLK_LOW()  gpio_put(PIN_JTAG_TCK, 0);
#endif

#ifdef DEBUG_TAP
#define JTAG_STATE_TEST_LOGIC_RESET  0
#define JTAG_STATE_RUN_TEST_IDLE     1
#define JTAG_STATE_SELECT_DR_SCAN    2
#define JTAG_STATE_CAPTURE_DR        3
#define JTAG_STATE_SHIFT_DR          4
#define JTAG_STATE_EXIT1_DR          5
#define JTAG_STATE_PAUSE_DR          6
#define JTAG_STATE_EXIT2_DR          7
#define JTAG_STATE_UPDATE_DR         8
#define JTAG_STATE_SELECT_IR_SCAN    9
#define JTAG_STATE_CAPTURE_IR       10
#define JTAG_STATE_SHIFT_IR         11
#define JTAG_STATE_EXIT1_IR         12
#define JTAG_STATE_PAUSE_IR         13
#define JTAG_STATE_EXIT2_IR         14
#define JTAG_STATE_UPDATE_IR        15

// state flow table, telling which state follows onto which state depending on TMS
const struct state_flow_S {
  uint8_t tms[2];
  const char *name;  
} state_flow[] = {
  //  next state when TMS == 0    next state when TMS == 1      state name
  { {JTAG_STATE_RUN_TEST_IDLE, JTAG_STATE_TEST_LOGIC_RESET }, "Test-Logic-Reset" }, // 0
  { {JTAG_STATE_RUN_TEST_IDLE, JTAG_STATE_SELECT_DR_SCAN   }, "Run-Test/Idle"    }, // 1
  
  { {JTAG_STATE_CAPTURE_DR,    JTAG_STATE_SELECT_IR_SCAN   }, "Select-DR-Scan"   }, // 2
  { {JTAG_STATE_SHIFT_DR,      JTAG_STATE_EXIT1_DR         }, "Capture-DR"       }, // 3
  { {JTAG_STATE_SHIFT_DR,      JTAG_STATE_EXIT1_DR         }, "Shift-DR"         }, // 4
  { {JTAG_STATE_PAUSE_DR,      JTAG_STATE_UPDATE_DR        }, "Exit1-DR"         }, // 5
  { {JTAG_STATE_PAUSE_DR,      JTAG_STATE_EXIT2_DR         }, "Pause-DR"         }, // 6
  { {JTAG_STATE_SHIFT_DR,      JTAG_STATE_UPDATE_DR        }, "Exit2-DR"         }, // 7
  { {JTAG_STATE_RUN_TEST_IDLE, JTAG_STATE_SELECT_DR_SCAN   }, "Update-DR"        }, // 8
  
  { {JTAG_STATE_CAPTURE_IR,    JTAG_STATE_TEST_LOGIC_RESET }, "Select-IR-Scan"   }, // 9
  { {JTAG_STATE_SHIFT_IR,      JTAG_STATE_EXIT1_IR         }, "Capture-IR"       }, // 10
  { {JTAG_STATE_SHIFT_IR,      JTAG_STATE_EXIT1_IR         }, "Shift-IR"         }, // 11
  { {JTAG_STATE_PAUSE_IR,      JTAG_STATE_UPDATE_IR        }, "Exit1-IR"         }, // 12
  { {JTAG_STATE_PAUSE_IR,      JTAG_STATE_EXIT2_IR         }, "Pause-IR"         }, // 13
  { {JTAG_STATE_SHIFT_IR,      JTAG_STATE_UPDATE_IR        }, "Exit2-IR"         }, // 14
  { {JTAG_STATE_RUN_TEST_IDLE, JTAG_STATE_SELECT_DR_SCAN   }, "Update-IR"        }  // 15
};

static uint8_t tap_state = JTAG_STATE_TEST_LOGIC_RESET;
static uint8_t tap_ir_bits;
static uint32_t tap_ir;
static uint32_t tap_dr_bits;
static uint8_t tap_dr[4], tap_dr_byte;  // we capture only the first 32 bits
static uint32_t tap_dr_sum;

const struct gowin_ir_S {
  int ir;
  const char *name;  
} gowin_ir[] = {
  { 0x00, "Bypass" },
  { 0x02, "Noop" },
  { 0x03, "Read SRAM" },
  { 0x05, "Erase SRAM" },
  { 0x09, "XFER Done" },
  { 0x11, "IDCode" },
  { 0x12, "Address Init" },
  { 0x13, "UserCode" },
  { 0x15, "ConfigEnable" },
  { 0x16, "Transfer SPI" },
  { 0x17, "Transfer Bitstream" },
  { 0x21, "Program Key" },  
  { 0x23, "Security" },  
  { 0x24, "Program EFuse" },  
  { 0x25, "Read Key" },
  { 0x29, "Program Key" },  
  { 0x3a, "ConfigDisable" },
  { 0x3c, "Reconfig" },
  { 0x3d, "BSCAN 2 SPI" },
  { 0x41, "Status" },
  { 0x42, "GAO#1" },
  { 0x43, "GAO#2" },
  { 0x71, "EFlash Program" },  
  { 0x75, "EFlash Erase" },  
  { 0x7a, "Switch to MCU JTAG" },  
  { 0xff, "Bypass" },
  {   -1, "<unknown command>" }  
};

static void jtag_tap_advance_state(uint8_t tms, uint8_t tdi) {
  // capture instruction register write
  if(tap_state == JTAG_STATE_SHIFT_IR) {
    if(tdi) tap_ir |= (1<<tap_ir_bits);
    tap_ir_bits++;
  }
  
  // capture data register write
  if(tap_state == JTAG_STATE_SHIFT_DR) {
    if(tdi && ((tap_dr_bits/8)<sizeof(tap_dr)))
      tap_dr[tap_dr_bits/8] |= (1<<(tap_dr_bits&7));

    // update sum, whenever the last bit of a byte
    // has been written
    if(tdi) tap_dr_byte |= (1<<(tap_dr_bits&7));
    if((tap_dr_bits&7) == 7) {
      tap_dr_sum += tap_dr_byte;
      tap_dr_byte = 0;
    }
    
    tap_dr_bits++;
  }

  // check if we'd do into TEST_LOGIC_RESET state
  if(tap_state != JTAG_STATE_TEST_LOGIC_RESET &&
     state_flow[tap_state].tms[tms] == JTAG_STATE_TEST_LOGIC_RESET) {
    jtag_highlight_debugf("TEST LOGIC RESET");
  }
    
  tap_state = state_flow[tap_state].tms[tms];

  // clear IR if we just entered the capture IR state
  if(tap_state == JTAG_STATE_CAPTURE_IR) {
    tap_ir_bits = 0;  
    tap_ir = 0;
  }

  if(tap_state == JTAG_STATE_CAPTURE_DR) {
    tap_dr_bits = 0;
    for(unsigned int i=0;i<sizeof(tap_dr);i++) tap_dr[i] = 0;
    tap_dr_sum = 0;
    tap_dr_byte = 0;
  }
    
  // display IR if we just entered the update IR state
  if(tap_state == JTAG_STATE_UPDATE_IR) {
    // since we know which FPGA we are dealing with, we can disect
    // this even further
    int i;
    for(i=0;gowin_ir[i].ir != -1 && gowin_ir[i].ir != (int)tap_ir;i++);
    jtag_highlight_debugf("IR %02lx/%d: GOWIN %s", tap_ir, tap_ir_bits, gowin_ir[i].name);
  }

  if(tap_state == JTAG_STATE_UPDATE_DR) {
    if(!(tap_dr_bits&7))  jtag_highlight_debugf("DR %lu bytes, sum %ld", tap_dr_bits/8, tap_dr_sum);
    else jtag_highlight_debugf("DR %lu bytes + %lu bits, sum %ld", tap_dr_bits/8, tap_dr_bits&7, tap_dr_sum);
    hexdump(tap_dr, sizeof(tap_dr));
  }
}

#ifdef DEBUG_JTAG
static const char *jtag_tap_state_name(void) {
  return state_flow[tap_state].name;
}
#endif
#endif

bool mcu_hw_jtag_is_active(void) {
  return jtag_is_active;
}

#ifdef USE_USB_JTAG
// Alternative JTAG transport: drive the FPGA via the Tang Nano 20K's
// onboard BL616 USB-JTAG bridge (MPSSE over USB) instead of bit-banged
// GPIO wiring. No GPIO pins are involved at all here, so "dir"/"data"
// only still serve to signal "enable" (dir&0x0f==0x0b, the same magic
// pattern the GPIO path checks) vs "disable" - kept for behavioral
// consistency with jtag_open()/jtag_close(), which are unmodified and
// still call this function the same way for every transport.
void mcu_hw_jtag_set_pins(uint8_t dir, __attribute__((unused)) uint8_t data) {
  if((dir & 0x0f) == 0x0b) {
    if(!tuh_ftdi_mounted()) {
      jtag_is_active = false;
      jtag_highlight_debugf("USB JTAG bridge not mounted - is the Tang Nano's USB-C cable plugged into the companion's host port?");
      return;
    }

    jtag_is_active = true;

    // send a bunch of 1's to return into Test-Logic-Reset state.
    mcu_hw_jtag_tms(1, 0b11111, 5);

    // send TMS 0/1/0/0 to get into SHIFT-DR state
    mcu_hw_jtag_tms(1, 0b0010, 4);

    // shift data into DR
    uint32_t idcode;
    mcu_hw_jtag_data(NULL, (uint8_t*)&idcode, 32);

    // finally return into Test-Logic-Reset state.
    mcu_hw_jtag_tms(1, 0b11111, 5);

    jtag_debugf("IDCODE = %08lx (via USB JTAG bridge)", idcode);

    // unlike the GPIO path, there's no nCFG/MODE pin based recovery
    // available over this transport if the FPGA doesn't respond
    if((idcode == 0xffffffff) || (idcode == 0x00000000))
      jtag_highlight_debugf("JTAG doesn't seem to work via the USB bridge either");
  } else
    jtag_is_active = false;
}
#else
void mcu_hw_jtag_set_pins(uint8_t dir, uint8_t data) {
  // bit order is TMS/TDO/TDI/TCK, for JTAG this will be IOII
  uint8_t pins[] = { PIN_JTAG_TCK, PIN_JTAG_TDI, PIN_JTAG_TDO, PIN_JTAG_TMS };

#ifdef DEBUG_JTAG
  jtag_debugf("PIN DIR 0x%02x, DATA 0x%02x", dir, data);
#endif

  // only the lowest four bits are actually implemented
  // TODO: consider another bit for RECONF
  for(int i=0;i<4;i++) {
    if(dir & (1<<i))  gpio_put(pins[i], (data & (1<<i))?1:0);
    gpio_set_dir(pins[i], (dir & (1<<i))?GPIO_OUT:GPIO_IN);
  }  

  // check if the pin direction pattern matches JTAG
  if((dir & 0x0f) == 0x0b) {
    jtag_is_active = true;

#ifdef DEBUG_JTAG
    jtag_debugf("DIR pattern matches JTAG");
#endif
    // JTAG may actually be disabled on the FPGA. Try to detect the
    // FPGA and if none is detected, try to reconfigure it
#ifdef USE_PIO_JTAG
    if(!pio_jtag.pio) {
      jtag_debugf("Enabling PIO JTAG on PIO2");
    
      // setup PIO JTAG for PIO2
      pio_jtag.pio = pio2;
      pio_jtag.pin_tck = PIN_JTAG_TCK;
      pio_jtag.pin_tdi = PIN_JTAG_TDI;
      pio_jtag.pin_tdo = PIN_JTAG_TDO;
      pio_jtag.pin_tms = PIN_JTAG_TMS;
      pio_jtag.write_pending = false;
      
      // Use 6MHz JTAG clock by default
      pio_jtag_init(&pio_jtag, pio_jtag_clock_value/1000);
    }
#endif

    // send a bunch of 1's to return into Test-Logic-Reset state.
    mcu_hw_jtag_tms(1, 0b11111, 5);
  
    // send TMS 0/1/0/0 to get into SHIFT-DR state
    mcu_hw_jtag_tms(1, 0b0010, 4);

    // shift data into DR
    uint32_t idcode;
    mcu_hw_jtag_data(NULL, (uint8_t*)&idcode, 32);
    
    // finally return into Test-Logic-Reset state.
    mcu_hw_jtag_tms(1, 0b11111, 5);
  
    jtag_debugf("IDCODE = %08lx", idcode);

    // anything but all 1's or all 0's indicates that JTAG seems to
    // be working
    if((idcode == 0xffffffff) || (idcode == 0x00000000)) {
      jtag_highlight_debugf("JTAG doesn't seem to work. Forcing non-flash reconfig");
      mcu_hw_fpga_reconfig(false);
    }
  } else
    jtag_is_active = false;
}
#endif // USE_USB_JTAG

// send up to 8 TMS bits with a given fixed TDI state
#ifdef USE_USB_JTAG
// sticky across a whole upload: a single dropped USB transfer should
// fail the upload, not just the one call that happened to hit it -
// see mcu_hw_jtag_last_xfer_ok()/mcu_hw_jtag_clear_xfer_error()
static volatile bool usb_jtag_xfer_failed = false;

// provided by the patched Pico-PIO-USB host (system/patches/)
extern volatile uint8_t pio_usb_out_burst;
extern volatile uint32_t pio_usb_out_stats[4];

// Bulk packets per USB frame while loading a core. 2 is what the BL616
// accepts without NAKs (measured 2026-11-25: 29.4 s down to 8.2 s; 3 and 4
// are no faster). 1 = the library's stock behaviour, used for the retry. The
// network "BENCH n" command overrides it for one load; the Pico reboots
// after every load, which restores this value.
volatile uint8_t usb_jtag_burst_setting = 2;
volatile uint8_t usb_jtag_retried = 0;
static bool usb_load_watchdog = false;

void mcu_hw_usb_burst_begin(void) {
  for(int i=0;i<4;i++) pio_usb_out_stats[i] = 0;
  pio_usb_out_burst = usb_jtag_burst_setting;
  // a hung experimental load must not need a human: reboot if no chunk
  // completes for 15 s. mcu_hw_reset() reboots after the load anyway.
  if(usb_jtag_burst_setting > 1) {
    watchdog_enable(15000, false);
    usb_load_watchdog = true;
  }
}

void mcu_hw_usb_burst_alive(void) {
  // once armed it stays armed, so a retry at one packet must feed it too
  if(usb_load_watchdog) watchdog_update();
}

// A load that failed with several packets per frame is tried once more the
// slow, proven way. Returns true if the caller should run the load again.
static bool usb_load_retry(bool ok) {
  if(ok || usb_jtag_burst_setting <= 1) return false;
  debugf("Core load failed, retrying with one packet per frame");
  usb_jtag_burst_setting = 1;
  usb_jtag_retried = 1;
  mcu_hw_usb_burst_alive();
  return true;
}

void mcu_hw_usb_burst_end(void) {
  pio_usb_out_burst = 1;
}

void mcu_hw_usb_burst_stats(unsigned long stats[4]) {
  for(int i=0;i<4;i++) stats[i] = pio_usb_out_stats[i];
}

bool mcu_hw_jtag_last_xfer_ok(void) {
  return !usb_jtag_xfer_failed;
}

bool mcu_hw_jtag_raw_write(const uint8_t *data, int length) {
  return length > 0 && length <= 4096 && tuh_ftdi_write(data, (uint16_t)length);
}

bool mcu_hw_jtag_raw_read(uint8_t *data, int length) {
  return length > 0 && length <= 64 && tuh_ftdi_read(data, (uint16_t)length);
}

void mcu_hw_jtag_clear_xfer_error(void) {
  usb_jtag_xfer_failed = false;
}

uint8_t mcu_hw_jtag_tms(uint8_t tdi, uint8_t data, int len) {
  // see the equivalent guard in mcu_hw_jtag_data(): don't pile more
  // commands onto a bridge a prior call already failed against
  if(usb_jtag_xfer_failed) return 0;

  uint8_t databyte = (uint8_t)(data & (uint8_t)((1 << len) - 1));
  if(tdi) databyte |= 0x80;

  // unconditional trace (not just on failure) so a full sequence can
  // be read back over jtaglog_server_task (port 6666) and compared
  // byte-for-byte against the validated reference trace - the OSD's
  // own "Show JTAG Log" screen only has room for 1 line under
  // USE_USB_JTAG, so it can't show a multi-step sequence like this
  gowin_jtag_log("TMS l=%d db=%#x", len, databyte);

  // the Tang Nano's BL616 bridge only correctly samples TDO for the
  // single-bit "clock TMS with read" opcode (0x6B) - verified against
  // a captured openFPGALoader trace and an earlier validated pyftdi
  // prototype (a captured trace, write_trace.log,
  // read_idcode_raw.py): every real occurrence of 0x6B there is
  // len==1, used for the last-DR-bit-during-TMS-transition trick;
  // every multi-bit TMS sequence (TLR reset, enter Shift-DR/IR) uses
  // the no-read opcode (0x4B) instead. Using 0x6B for those multi-bit
  // cases - what this function did before - reads back as all zeros
  // on this bridge, which is exactly the "idc=0" failure seen on real
  // hardware. Every len>1 caller in jtag.c already ignores this
  // function's return value, so skipping the read there is safe.
  if(len == 1) {
    uint8_t cmd[4] = { MPSSE_CLOCK_TMS_WITH_READ, (uint8_t)(len - 1), databyte, MPSSE_SEND_IMMEDIATE };
    uint8_t rx = 0;
    // if the write itself failed, the bridge never received (or only
    // partially received) this command - don't bother waiting out the
    // read's full timeout for a reply that was never coming
    if(!tuh_ftdi_write(cmd, sizeof(cmd))) {
      usb_jtag_xfer_failed = true;
      gowin_jtag_log("tms write fail len=%d", len);
      return rx;
    }

    if(!tuh_ftdi_read(&rx, 1)) {
      usb_jtag_xfer_failed = true;
      gowin_jtag_log("tms read fail len=%d", len);
    } else {
      gowin_jtag_log("TMS rx=%#x", rx);
    }
    return rx;
  }

  uint8_t cmd[3] = { MPSSE_CLOCK_TMS_NO_READ, (uint8_t)(len - 1), databyte };
  if(!tuh_ftdi_write(cmd, sizeof(cmd))) {
    usb_jtag_xfer_failed = true;
    gowin_jtag_log("tms write fail len=%d", len);
  }
  return 0;
}

#else
uint8_t mcu_hw_jtag_tms(uint8_t tdi, uint8_t data, int len) {
#ifdef USE_PIO_JTAG
  uint8_t rx = 0;
  pio_jtag_write_tms(&pio_jtag, true, tdi, &data, &rx, len);
  return rx;
#else
  int dlen = len & 7;
  uint8_t mask = 1;
  uint8_t rx = 0;

  gpio_put(PIN_JTAG_TDI, tdi);  

  while(len--) {
    gpio_put(PIN_JTAG_TMS, (data & mask)?1:0);  
    MCU_HW_JTAG_CLK_HI();

#ifdef DEBUG_TAP
    jtag_tap_advance_state((data & mask)?1:0, tdi);
#ifdef DEBUG_JTAG
    jtag_debugf("TMS %d TDI %d TDO %d -> %s", (data & mask)?1:0, tdi, gpio_get(PIN_JTAG_TDO),
		jtag_tap_state_name());
#endif
#else
#ifdef DEBUG_JTAG
    jtag_debugf("TMS %d TDI %d TDO %d", (data & mask)?1:0, tdi, gpio_get(PIN_JTAG_TDO));
#endif
#endif
    
    if(gpio_get(PIN_JTAG_TDO)) rx |= mask;
    
    MCU_HW_JTAG_CLK_LOW();

    mask <<= 1;
  }

  // adjust for the fact that we aren't really shifting
  if(dlen) rx <<= 8-dlen;
  return rx;
#endif
}
#endif // USE_USB_JTAG

#ifdef USE_USB_JTAG
// len is NOT always a multiple of 8 - an earlier version of this
// function wrongly assumed it was (based on checking only
// gowin_writeSRAM_transfer()'s "not last chunk" call site), which
// silently truncated or outright dropped every other real caller:
// jtag_command_u08() shifts IR commands 7 bits at a time, and
// jtag_shiftDR()/jtag_shiftDR_part() call with "len-1" to leave the
// final bit for a separate TMS-combined transfer, so a 32-bit
// status/IDCODE/USERCODE read arrives here as len=31. MPSSE's
// byte-oriented commands can't express a non-byte-aligned length, so
// split into a byte-aligned portion (if any) plus a 1-7 bit remainder
// handled by the dedicated bit-oriented opcodes, matching exactly how
// a real openFPGALoader run against this same bridge was observed to
// do it (captured via an instrumented build, e.g. "writeTDI len : 32
// 31 3 7" - 31 bits as 3 bytes + 7 bits).
void mcu_hw_jtag_data(uint8_t *txd, uint8_t *rxd, int len) {
  if(len <= 0) return;

  // a prior call already failed and the bridge's command/response
  // queue may be desynced - don't pile more commands onto it. The
  // caller (gowin.c) only checks mcu_hw_jtag_last_xfer_ok() once at
  // the end of a whole upload's transfer loop, so without this, every
  // remaining chunk after an early failure would still get queued
  if(usb_jtag_xfer_failed) {
    if(rxd) memset(rxd, 0, (size_t)((len + 7) >> 3));
    return;
  }

  int num_bytes = len >> 3;
  int rem_bits = len & 7;

  if(num_bytes > 0) {
    uint16_t n_minus_1 = (uint16_t)(num_bytes - 1);
    uint8_t header[3] = {
      (uint8_t)(rxd ? MPSSE_CLOCK_BYTES_RW : MPSSE_CLOCK_BYTES_OUT),
      (uint8_t)(n_minus_1 & 0xff),
      (uint8_t)((n_minus_1 >> 8) & 0xff)
    };
    if(!tuh_ftdi_write(header, sizeof(header))) {
      usb_jtag_xfer_failed = true;
      gowin_jtag_log("data header write fail len=%d nb=%d", len, num_bytes);
    }

    if(txd) {
      if(!usb_jtag_xfer_failed && !tuh_ftdi_write(txd, (uint16_t)num_bytes)) {
        usb_jtag_xfer_failed = true;
        gowin_jtag_log("data txd write fail nb=%d", num_bytes);
      }
    } else {
      // caller doesn't care what we send (e.g. reading IDCODE/status) -
      // fill with 0xFF to match the sequence captured from a known-good
      // openFPGALoader run against this exact bridge
      static const uint8_t ff_buf[64] = {
        [0 ... 63] = 0xff
      };
      int remaining = num_bytes;
      while(remaining > 0 && !usb_jtag_xfer_failed) {
        int chunk = remaining < (int)sizeof(ff_buf) ? remaining : (int)sizeof(ff_buf);
        if(!tuh_ftdi_write(ff_buf, (uint16_t)chunk)) {
          usb_jtag_xfer_failed = true;
          gowin_jtag_log("data ff write fail remaining=%d", remaining);
        }
        remaining -= chunk;
      }
    }

    if(rxd) {
      // zero first: a failed/incomplete USB transfer must not leave
      // the caller's buffer as uninitialized stack garbage, since
      // mcu_hw_jtag_set_pins() treats an all-zero IDCODE as "JTAG
      // doesn't seem to work" - that detection only works if a
      // failed read actually produces zeros rather than whatever
      // happened to be on the stack
      memset(rxd, 0, (size_t)num_bytes);
    }

    // the header/data write above already failed - the bridge never
    // received (or only partially received) this command, so don't
    // queue the bit-remainder or wait out a read that was never coming
    if(usb_jtag_xfer_failed) return;
  }

  // bit-level remainder: the source/dest byte at index num_bytes
  // holds these bits in its low bits (same convention the GPIO path's
  // own bit-level loop uses for txd, and jtag.c expects for rxd)
  if(rem_bits > 0) {
    uint8_t txbyte = txd ? txd[num_bytes] : 0xff;
    uint8_t header2[2] = {
      (uint8_t)(rxd ? MPSSE_CLOCK_BITS_RW : MPSSE_CLOCK_BITS_OUT),
      (uint8_t)(rem_bits - 1)
    };
    if(!tuh_ftdi_write(header2, sizeof(header2))) {
      usb_jtag_xfer_failed = true;
      gowin_jtag_log("data rembits header2 write fail rem=%d", rem_bits);
    }
    if(!usb_jtag_xfer_failed && !tuh_ftdi_write(&txbyte, 1)) {
      usb_jtag_xfer_failed = true;
      gowin_jtag_log("data rembits txbyte write fail rem=%d", rem_bits);
    }
    if(rxd) rxd[num_bytes] = 0;

    if(usb_jtag_xfer_failed) return;
  }

  if(rxd) {
    uint8_t send_immediate = MPSSE_SEND_IMMEDIATE;
    if(!tuh_ftdi_write(&send_immediate, 1)) {
      usb_jtag_xfer_failed = true;
      gowin_jtag_log("data send_immediate write fail");
    }

    // One combined read for the byte-portion plus bit-remainder, not
    // two separate tuh_ftdi_read() calls: the FTDI bridge prepends its
    // 2-byte modem-status header once per USB packet it actually
    // sends, not once per logical MPSSE read command queued before a
    // single SEND_IMMEDIATE - for a response this short (at most 4
    // bytes), both the byte-portion and bit-remainder data land in the
    // same packet with a single header, so a second tuh_ftdi_read()
    // call here would wait for a second header+byte that never
    // arrives as its own packet, until it times out.
    int total = num_bytes + (rem_bits > 0 ? 1 : 0);
    if(total > 0) {
      uint8_t combined[5]; // 3 bytes (largest real IR/status chunk) + 1 bit-remainder byte, plus headroom
      if(total > (int)sizeof(combined) || !tuh_ftdi_read(combined, (uint16_t)total)) {
        usb_jtag_xfer_failed = true;
        gowin_jtag_log("data combined read fail total=%d", total);
      } else {
        if(num_bytes > 0) memcpy(rxd, combined, (size_t)num_bytes);
        if(rem_bits > 0)
          // MPSSE partial-byte reads are left-justified (MSB-first) by
          // the hardware - same convention jtag.c expects and the
          // GPIO path produces via its own bit-accumulation, so used
          // as-is
          rxd[num_bytes] = combined[num_bytes];
        // unconditional trace - see the equivalent comment in
        // mcu_hw_jtag_tms() for why this needs reading back over
        // jtaglog_server_task rather than the OSD's 1-line screen
        gowin_jtag_log("DATA nb=%d rb=%d -> %02x%02x%02x%02x", num_bytes, rem_bits,
                        combined[0], combined[1], combined[2], combined[3]);
      }
    }
  }
}
#else
void mcu_hw_jtag_data(uint8_t *txd, uint8_t *rxd, int len) {
#ifdef USE_PIO_JTAG
  // jtag_debugf("mcu_hw_jtag_data(%p,%p,%d)", txd, rxd, len);
  pio_jtag_write_tdi_read_tdo(&pio_jtag, true, txd, rxd, len);
#else
  uint8_t mask = 1;
  int dlen = len & 7;

#ifdef DEBUG_TAP
  // data transmissions are only expected in states SHIFT_DR and SHIFT_IR
  if((tap_state != JTAG_STATE_SHIFT_IR) && (tap_state != JTAG_STATE_SHIFT_DR))
    jtag_debugf("Warning: data i/o in non-shifting state %d!", tap_state);
#endif

  // data transmission always keeps TMS at zero
  gpio_put(PIN_JTAG_TMS, 0);

  // special version for txd-only with a multiple of 8 bits
  // as that's the most common case
  if(txd && !rxd && !(len&7)) {
#ifdef DEBUG_TAP
    for(int i=0;i<len;i++)
      jtag_tap_advance_state(0, txd[i>>3] & (1<<(i&7)));
#endif

    len >>= 3;
    while(len--) {
      // set data bit and clock tck at once
      gpio_put(PIN_JTAG_TDI, *txd & 0x01); MCU_HW_JTAG_CLK_HI(); MCU_HW_JTAG_CLK_LOW();
      gpio_put(PIN_JTAG_TDI, *txd & 0x02); MCU_HW_JTAG_CLK_HI(); MCU_HW_JTAG_CLK_LOW();
      gpio_put(PIN_JTAG_TDI, *txd & 0x04); MCU_HW_JTAG_CLK_HI(); MCU_HW_JTAG_CLK_LOW();
      gpio_put(PIN_JTAG_TDI, *txd & 0x08); MCU_HW_JTAG_CLK_HI(); MCU_HW_JTAG_CLK_LOW();
      gpio_put(PIN_JTAG_TDI, *txd & 0x10); MCU_HW_JTAG_CLK_HI(); MCU_HW_JTAG_CLK_LOW();
      gpio_put(PIN_JTAG_TDI, *txd & 0x20); MCU_HW_JTAG_CLK_HI(); MCU_HW_JTAG_CLK_LOW();
      gpio_put(PIN_JTAG_TDI, *txd & 0x40); MCU_HW_JTAG_CLK_HI(); MCU_HW_JTAG_CLK_LOW();
      gpio_put(PIN_JTAG_TDI, *txd & 0x80); MCU_HW_JTAG_CLK_HI(); MCU_HW_JTAG_CLK_LOW();
      txd++;
    }
  } else {  
    while(len) {
      // send 1 of nothing was given
      int tx_bit = txd?((*txd & mask)?1:0):1;
      
      // set data bit and clock tck at once
      gpio_put(PIN_JTAG_TDI, tx_bit);  
      MCU_HW_JTAG_CLK_HI();
      
#ifdef DEBUG_TAP
      jtag_tap_advance_state(0, tx_bit);
#endif
      
#ifdef DEBUG_JTAG
      jtag_debugf("TMS 0 TDI %d TDO %d", tx_bit, gpio_get(PIN_JTAG_TDO));
#endif
      
      if(rxd) {
	// shift in from lsb
	if(gpio_get(PIN_JTAG_TDO)) *rxd |=  mask;
	else                       *rxd &= ~mask;
      }
      
      MCU_HW_JTAG_CLK_LOW();
      
      // advance bit mask
      mask <<= 1;
      if(!mask) {
	mask = 0x01;
	if(rxd) rxd++;      
	if(txd) txd++;
      }
      len--;
    }    
  }

  // We aren't really shifting, but instead setting bits
  // via mask. This makes a difference for the last byte
  // when not reading all 8 bits
  if(dlen && rxd) {
    // jtag_highlight_debugf("last byte %02x, rshift = %d", *rxd, dlen);
    *rxd <<= 8-dlen;
  }
#endif
}
#endif // USE_USB_JTAG

void mcu_hw_jtag_toggleClk(uint32_t clk_len) {
#ifdef USE_USB_JTAG
  // This WAS wrongly assumed unused on this path - it's actually
  // called by gowin_eraseSRAM()'s mandatory post-erase wait
  // (jtag_clk_us(10000) etc.), and silently no-op'ing it removed a
  // real timing requirement. jtag_clk_us(us) encodes the wait as
  // "us*15" clock cycles (see jtag.h) for the GPIO/PIO transports;
  // what actually matters here is elapsed time for the FPGA's
  // internal erase state machine to finish, not literally pulsing
  // TCK, so recover the intended microsecond duration and just wait
  // it out directly rather than spending USB round-trips clocking
  // dummy bytes.
  busy_wait_us(clk_len / 15);
#elif defined(USE_PIO_JTAG)
  // this is being used if the MCU is locally generating JTAG signales e.g. when
  // uploading a core from sd card
  pio_jtag_write_tdi(&pio_jtag, true, NULL, clk_len);
#else
  while(clk_len--) {
    MCU_HW_JTAG_CLK_HI();
    MCU_HW_JTAG_CLK_LOW();
  }
#endif
}

void mcu_hw_jtag_set_clock(uint32_t clk) {
  // Only PIO mode actually allows to adjust the clock. GPIO mode
  // will always run at ~6MHz
#ifdef USE_PIO_JTAG
  jtag_debugf("mcu_hw_jtag_set_clock(%lu)", clk);
  pio_jtag_clock_value = clk;
  
  pio_jtag_set_clk_freq(&pio_jtag, clk/1000);
#endif  
}

static void mcu_hw_jtag_init(void) {
  // -------- init FPGA control pins ---------

#if (MISTLE_BOARD == 4) || (MISTLE_BOARD == 6)
  // FPGA mode pins. Init as inputs, so the buttons work
  gpio_init(PIN_MODE0); // gpio_put(PIN_MODE0, 0);
  gpio_set_dir(PIN_MODE0, GPIO_IN);
  gpio_init(PIN_MODE1); // gpio_put(PIN_MODE1, 0);
  gpio_set_dir(PIN_MODE1, GPIO_IN);

  // FPGA reconfig pin, active low
  gpio_init(PIN_nCFG); gpio_put(PIN_nCFG, 1);
  gpio_set_dir(PIN_nCFG, GPIO_OUT);
#endif
#ifndef USE_USB_JTAG
  // -------- init FPGA JTAG pins ---------
  gpio_init(PIN_JTAG_TCK); gpio_init(PIN_JTAG_TDI);
  gpio_init(PIN_JTAG_TMS); gpio_init(PIN_JTAG_TDO);
  // init to all input, the JTAG engine will reconfigure
  // them if required
#endif
  mcu_hw_jtag_set_pins(0x00, 0x00);
}

void mcu_hw_fpga_reconfig(bool run) {
  // alternally the FPGA may be put into a mode != 00 to
  // suppress MSPI loading
#if MISTLE_BOARD == 4 || MISTLE_BOARD == 6
  if(!run) {
    gpio_put(PIN_MODE0, 1); gpio_set_dir(PIN_MODE0, GPIO_OUT);
    gpio_put(PIN_MODE1, 0); gpio_set_dir(PIN_MODE1, GPIO_OUT);
  }

  // trigger FPGA reconfiguration
  gpio_put(PIN_nCFG, 0);  vTaskDelay(pdMS_TO_TICKS(1));
  gpio_put(PIN_nCFG, 1);  vTaskDelay(pdMS_TO_TICKS(100));

  // make mode pins input, so the buttons S1/S2 connected to them work
  gpio_set_dir(PIN_MODE0, GPIO_IN);
  gpio_set_dir(PIN_MODE1, GPIO_IN);  
#endif
}
#endif

#ifdef PIN_3WAY_SELECT
static void button_irq_handler(void) {
  if(gpio_get_irq_event_mask(PIN_3WAY_CLICK) & GPIO_IRQ_EDGE_FALL) {
    gpio_acknowledge_irq(PIN_3WAY_CLICK, GPIO_IRQ_EDGE_FALL);
    menu_notify(MENU_EVENT_TOGGLE);
  }
}
#endif

void mcu_hw_init(void) {
  // default 125MHz is not appropriate for PIO USB. Sysclock should be multiple of 12MHz.
  // some devices won't enumerate propery below ~16*12Mhz
  set_sys_clock_khz(16*12000, true);
  // the peripherals (SPI to the FPGA, the debug UART) from the same clock, so
  // the link can be run above 12 MHz
  clock_configure_undivided(clk_peri, 0, CLOCKS_CLK_PERI_CTRL_AUXSRC_VALUE_CLK_SYS,
                            16 * 12000 * 1000);
  
  stdio_init_all();    // ... so stdio can adjust its bit rate
#if MISTLE_BOARD == 2
  // the waveshare mini does not support SWD and we thus use a simpler (slower) UART
  uart_set_baudrate(uart0, 460800);  
#else
  uart_set_baudrate(uart0, 921600);
#endif
  
#ifdef PICO_RP2350
  debugf( LOGO "        FPGA Companion for RP2350\r\n");
#else
  debugf( LOGO "        FPGA Companion for RP2040\r\n");
#endif

  uint8_t txbuf[4] = {0x9f};
  uint8_t rxbuf[4] = {0};
  flash_do_cmd(txbuf, rxbuf, 4);
  debugf("Flash manufacturer ID: %02x", rxbuf[1]);
  debugf("Flash memory type: %02x", rxbuf[2]);
  if(rxbuf[3] < 10)      debugf("Flash size: %d", 1 << rxbuf[3]);
  else if(rxbuf[3] < 20) debugf("Flash size: %dKB", 1 << (rxbuf[3]-10));
  else                   debugf("Flash size: %dMB", 1 << (rxbuf[3]-20));
  
#if CFG_TUH_RPI_PIO_USB == 0
  debugf("Using native USB");
#else
  debugf("USB D+/D- on GP%d and GP%d", PIO_USB_DP_PIN_DEFAULT, PIO_USB_DP_PIN_DEFAULT+1);
#endif

  mcu_hw_spi_init();

#ifdef PIN_3WAY_SELECT
  // Initialize 3WAY button as input and use it as a menu
  // button during runtime. This would be extended to use the
  // 3way on the Mini20K to control the menu
  gpio_init(PIN_3WAY_SELECT);
  gpio_set_dir(PIN_3WAY_SELECT, GPIO_IN);
  gpio_pull_up(PIN_3WAY_SELECT);
  gpio_set_irq_enabled(PIN_3WAY_SELECT, GPIO_IRQ_EDGE_FALL, true);
  gpio_add_raw_irq_handler(PIN_3WAY_SELECT, button_irq_handler);  
#endif
  
  // initialize the LED gpios
#ifdef LED_MOUSE_PIN
  debugf("LED MOUSE    = %d", LED_MOUSE_PIN);
  gpio_init(LED_MOUSE_PIN);
  gpio_set_dir(LED_MOUSE_PIN, GPIO_OUT);
  gpio_put(LED_MOUSE_PIN, 0);
#endif
#ifdef LED_KEYBOARD_PIN
  debugf("LED KEYBOARD = %d", LED_KEYBOARD_PIN);
  gpio_init(LED_KEYBOARD_PIN);
  gpio_set_dir(LED_KEYBOARD_PIN, GPIO_OUT);
  gpio_put(LED_KEYBOARD_PIN, 0);
#endif
#ifdef LED_JOYSTICK_PIN
  debugf("LED JOYSTICK = %d", LED_JOYSTICK_PIN);
  gpio_init(LED_JOYSTICK_PIN);
  gpio_set_dir(LED_JOYSTICK_PIN, GPIO_OUT);
  gpio_put(LED_JOYSTICK_PIN, 0);
#endif
  
  tuh_hid_set_default_protocol(HID_PROTOCOL_REPORT);
  //  tuh_init(BOARD_TUH_RHPORT);
  tusb_rhport_init_t host_init = {
    .role = TUSB_ROLE_HOST,
    .speed = TUSB_SPEED_AUTO
  };
  tusb_init(BOARD_TUH_RHPORT, &host_init);
  
#if (MISTLE_BOARD == 4) || (MISTLE_BOARD == 5) || (MISTLE_BOARD == 6)
#if !defined(USE_USB_JTAG)
  tusb_rhport_init_t dev_init = {
    .role = TUSB_ROLE_DEVICE,
    .speed = TUSB_SPEED_AUTO
  };
  tusb_init(BOARD_TUD_RHPORT, &dev_init);
#endif
#endif

  xTaskCreate(pio_usb_task, "usb_task", 2048, NULL, configMAX_PRIORITIES, &pio_usb_task_handle);

#ifdef WS2812_PIN
  uint offset = pio_add_program(pio0, &ws2812_program);  
  ws2812_program_init(pio0, 0, offset, WS2812_PIN, 800000, 0);

  TimerHandle_t led_timer_handle =
    xTimerCreate("LED timer", pdMS_TO_TICKS(200), pdTRUE, NULL, ws_led_timer);
  xTimerStart(led_timer_handle, 0);
#endif

#if !defined(WS2812_PIN) || defined(ENABLE_WIFI)
  // a regular non-ws2812 led or the wifi detection needs gpio25  
  gpio_init(PICO_DEFAULT_LED_PIN);
  gpio_set_dir(PICO_DEFAULT_LED_PIN, GPIO_OUT);
#endif
  
#ifdef ENABLE_WIFI
  // gpio25 on the pico-w/pico2-w is cs for the wifi module but also disconnects
  // the vsys input. On a regular non-w pico it controls the on-board led and vsys
  // monitoring is permanently enabled. So if we can read a sane VSYS voltage with
  // gpio25 being low, then we are on a regular non-w pico
  gpio_put(PICO_DEFAULT_LED_PIN, 0);
  
  adc_init();
  adc_gpio_init(29);
  adc_select_input(3);
  sleep_ms(10);  // wait a few ms to get a stable value

  uint16_t result = adc_read();
  debugf("ADC3 value: 0x%03x/%d -> VSYS = %.2fV", result, result, result * 3.3 / 65536 * 33);	 
  is_pico_w = result < 0x100;
  
  if(!is_pico_w)
#endif
    {
#ifndef WS2812_PIN
      // the LED pin has already been setup to detect a PICO-W
      gpio_put(PICO_DEFAULT_LED_PIN, !PICO_DEFAULT_LED_PIN_INVERTED);
      
      TimerHandle_t led_timer_handle =
	xTimerCreate("LED timer", pdMS_TO_TICKS(200), pdTRUE, NULL, led_timer);
      xTimerStart(led_timer_handle, 0);
#endif

      // start a init thread
      xTaskCreate(asix_net_task, (char *)"asix_net_task", 2048, NULL, configMAX_PRIORITIES-10, NULL);
    }
#ifdef ENABLE_WIFI
  else {
    xTaskCreate(wifi_task, (char *)"wifi_task", 2048, NULL, configMAX_PRIORITIES-10, NULL);  
  }
#endif

  debugf("Running on core %d", get_core_num());
  debugf("SDK heap total: %ld, free: %ld", getTotalHeap() ,getFreeHeap());
  debugf("FreeRTOS heap total: %u, free: %u", configTOTAL_HEAP_SIZE, xPortGetFreeHeapSize());

#ifdef ENABLE_JTAG
  mcu_hw_jtag_init();
#if defined(ENABLE_WIFI) && defined(DEBUG_JTAG_NETWORK_TOOLS)
  // unauthenticated plaintext TCP: anyone on the same network can read
  // the jtag log or directly bit-bang the FPGA's JTAG pins. Debug-only,
  // off by default - build with -DDEBUG_JTAG_NETWORK_TOOLS=ON to use.
#ifdef DEBUG_JTAG_LOG_SERVER
  xTaskCreate(jtaglog_server_task, (char *)"jtaglog_server_task", 2048, NULL, configMAX_PRIORITIES-10, NULL);
#endif
  xTaskCreate(bootsel_server_task, (char *)"bootsel_server_task", 1024, NULL, configMAX_PRIORITIES-10, NULL);
#if !defined(USE_USB_JTAG)
  xTaskCreate(jtagraw_server_task, (char *)"jtagraw_server_task", 2048, NULL, configMAX_PRIORITIES-10, NULL);
#endif
#endif
#endif
}

extern TaskHandle_t com_task_handle;
extern TaskHandle_t menu_handle;

void mcu_hw_upload_core(char *name) {
  debugf("Request to upload core %s", name);  
#ifdef ENABLE_JTAG

  // if the core is to be loaded from sd card, then the hw may need
  // to hand card access over from FPGA to the MCU
#if MISTLE_BOARD == 4 || MISTLE_BOARD == 6   // DEV20k/DEV25K
  if(strncasecmp(name, "/sd", 3) == 0)
    sdio_take_over();
#endif
  
  // stop various tasks so they don't interfere with the
  // download. We don't have to care about any consequences
  // as we'll reboot afterwards, anyways
#ifdef ENABLE_BLUETOOTH
  bluetooth_stop();
#endif
  vTaskDelete(com_task_handle);
  com_task_handle = NULL;

  // disable SPI interrupts to prevent main IRQ handler from running
  gpio_set_irq_enabled(SPI_IRQ_PIN, GPIO_IRQ_LEVEL_LOW, false);

  // stop the USB task. This requires the sector read routine to
  // call the tuh_task while waiting
  vTaskDelete(pio_usb_task_handle);
  pio_usb_task_handle = NULL;

  // TODO: Check why this locks up ...
  //  vTaskDelete(menu_handle);
  //  menu_handle = NULL;
#ifdef USE_USB_JTAG
  if(usb_load_retry(gowin_upload_core(name)))
    gowin_upload_core(name);
#else
  gowin_upload_core(name);
#endif

  // restart companion to cope with new core
  mcu_hw_reset();
#endif
}

// Same teardown/upload/reboot sequence as mcu_hw_upload_core(), but
// for a core streamed from a webserver (see gowin_upload_core_http())
// instead of one already sitting on a USB stick/SD card - the JTAG
// parts of that flow (IDCODE check, status polls) still need
// pio_usb_task torn down the same way, since this board's JTAG
// transport is itself USB-based.
#ifdef USE_USB_JTAG
void mcu_hw_erase_test(void) {
  debugf("Erase test: emptying the FPGA");
  vTaskDelete(com_task_handle);
  com_task_handle = NULL;
  gpio_set_irq_enabled(SPI_IRQ_PIN, GPIO_IRQ_LEVEL_LOW, false);
  vTaskDelete(pio_usb_task_handle);
  pio_usb_task_handle = NULL;
  gowin_erase_only();
  mcu_hw_reset();
}
#endif

void mcu_hw_upload_core_http(const char *url) {
  debugf("Request to upload core via HTTP: %s", url);
#ifdef ENABLE_JTAG
#ifdef ENABLE_BLUETOOTH
  // a connected pad shares the radio with the download that feeds the FPGA
  bluetooth_stop();
#endif
  vTaskDelete(com_task_handle);
  com_task_handle = NULL;

  gpio_set_irq_enabled(SPI_IRQ_PIN, GPIO_IRQ_LEVEL_LOW, false);

  vTaskDelete(pio_usb_task_handle);
  pio_usb_task_handle = NULL;

#ifdef USE_USB_JTAG
  if(usb_load_retry(gowin_upload_core_http(url)))
    gowin_upload_core_http(url);
#else
  gowin_upload_core_http(url);
#endif

  mcu_hw_reset();
#endif
}

#ifdef ENABLE_CORE_STORE
// As mcu_hw_upload_core_http(), from the copy staged in flash. The radio plays
// no part, so Bluetooth is only switched off if the core has to be fetched.
bool mcu_hw_jtag_wait(uint32_t ms) {
#if defined(ENABLE_JTAG) && defined(USE_USB_JTAG)
  for(uint32_t waited = 0; !tuh_ftdi_mounted(); waited += 100) {
    if(waited >= ms) return false;
    vTaskDelay(pdMS_TO_TICKS(100));
  }
  vTaskDelay(pdMS_TO_TICKS(500));     // let it settle
#else
  (void)ms;
#endif
  return true;
}

void mcu_hw_upload_core_staged(const uint8_t *data, uint32_t size, const char *url) {
  debugf("Loading the staged core");
  if(com_task_handle && com_task_handle != xTaskGetCurrentTaskHandle())
    vTaskDelete(com_task_handle);
  com_task_handle = NULL;
  gpio_set_irq_enabled(SPI_IRQ_PIN, GPIO_IRQ_LEVEL_LOW, false);
  vTaskDelete(pio_usb_task_handle);
  pio_usb_task_handle = NULL;

  bool ok = gowin_upload_core_memory(data, size);
  if(usb_load_retry(ok)) ok = gowin_upload_core_memory(data, size);
  if(!ok) {
#ifdef ENABLE_BLUETOOTH
    bluetooth_stop();
#endif
    gowin_upload_core_http(url);
  }
  mcu_hw_reset();
}
#endif

#ifdef ENABLE_CORE_SWITCH
// ---- changing the core without a restart (session.c) ------------------------

#define USB_BURST_DEFAULT 2     // as usb_jtag_burst_setting starts out
// how long a re-started USB host may take to find the bridge behind the hub
#define LINK_WAIT_MS 8000
// the RP2350's watchdog goes to a little over 16 s
#define GUARD_MS 16000

void mcu_hw_guard(bool on) {
  if(on) {
    watchdog_enable(GUARD_MS, false);
    usb_load_watchdog = true;
  } else {
    usb_load_watchdog = false;
    watchdog_disable();
  }
}

void mcu_hw_guard_feed(void) { mcu_hw_usb_burst_alive(); }

bool mcu_hw_usb_park(void) {
  if(!pio_usb_task_handle) return true;         // parked already
  usb_parked = false;
  usb_park_wanted = true;
  for(int i = 0; i < 500 && !usb_parked; i++) vTaskDelay(pdMS_TO_TICKS(10));
  if(!usb_parked) {
    usb_park_wanted = false;
    return false;
  }
  // ftdi_host.c and the stick's reads run tuh_task() when this is not set
  parked_usb_task = pio_usb_task_handle;
  pio_usb_task_handle = NULL;
  return true;
}

void mcu_hw_usb_resume(void) {
  if(pio_usb_task_handle || !parked_usb_task) return;
  pio_usb_task_handle = parked_usb_task;
  parked_usb_task = NULL;
  usb_park_wanted = false;
}

// runs the parked USB host for "ms"
static void usb_pump(int ms) {
  TickType_t from = xTaskGetTickCount();
  do {
    for(int i = 0; i < 100; i++) tuh_task();
    mcu_hw_guard_feed();
    vTaskDelay(1);
  } while(xTaskGetTickCount() - from < pdMS_TO_TICKS(ms));
}

bool mcu_hw_link_suspect(void) { return flash_written || !tuh_ftdi_mounted(); }

// Takes the USB host down and up again, which resets the bus: the hub and what
// is behind it are found afresh, as they are after a restart of the machine.
// Wired keyboards and pads go away for a moment; Bluetooth is not touched.
bool mcu_hw_link_restart(void) {
  debugf("USB: restarting the host");
  mcu_hw_guard_feed();
  flash_written = false;
  if(!tusb_deinit(BOARD_TUH_RHPORT)) debugf("USB: deinit failed");
  vTaskDelay(pdMS_TO_TICKS(100));       // the bus has been quiet long enough
  tusb_rhport_init_t host_init = { .role = TUSB_ROLE_HOST, .speed = TUSB_SPEED_AUTO };
  if(!tusb_init(BOARD_TUH_RHPORT, &host_init)) {
    debugf("USB: init failed");
    return false;
  }
  tuh_hid_set_default_protocol(HID_PROTOCOL_REPORT);
  for(int waited = 0; waited < LINK_WAIT_MS && !tuh_ftdi_mounted(); waited += 20)
    usb_pump(20);
  usb_pump(500);                        // let it settle
  debugf("USB: bridge %s", tuh_ftdi_mounted() ? "found" : "NOT found");
  return tuh_ftdi_mounted();
}

// the staged copy of the menu, if that is what the slot holds
static const uint8_t *staged_menu(char *key, uint32_t *size) {
  cs_io_t io = {0};
  if(!mcu_hw_core_store_flash(&io) || !cs_peek(&io, key, size) ||
     strncmp(key, "Menu ", 5)) return NULL;
  return cs_data(&io);
}

static bool load_staged_menu(void) {
  static char key[CS_KEY];
  uint32_t size;
  const uint8_t *data = staged_menu(key, &size);
  if(!data || !gowin_upload_core_memory(data, size)) return false;
  menu_note_load(MU_FROM_CARD, key);
  return true;
}

// The menu into the FPGA's flash (SW_WRITE_MENU), and then a menu running again:
// the flash's if it was written and starts, else the staged copy.
static bool write_menu(const sw_request_t *request, sw_try_t attempt) {
  if(attempt == SW_TRY_FIRST) {         // written once, whatever follows
    cs_io_t io = {0};
    mf_result_t result = MF_BAD_IMAGE;
#ifndef MENU_NO_FLASH_WRITE
    if(mcu_hw_core_store_flash(&io) && cs_holds(&io, request->key, request->size))
      result = (mf_result_t)gowin_menu_flash_write(cs_data(&io), request->size,
                                                   request->crc, request->head);
#else
    (void)io;
#endif
    menu_flash_written(request, result);
    mcu_hw_guard_feed();
    if(result == MF_OK) {
      if(gowin_fpga_restart()) {
        menu_note_load(MU_FROM_FLASH, NULL);
        return true;
      }
      menu_note_flash_failed();
    }
    mcu_hw_guard_feed();
  }
  return load_staged_menu();
}

bool mcu_hw_recover_menu(void) {
  // a core loaded on purpose that merely does not answer is left alone
  if(gowin_load_stands()) return false;
  menu_note_flash_failed();
  if(!mcu_hw_jtag_wait(2000) || !mcu_hw_usb_park()) return false;
  mcu_hw_guard(true);           // a hung load ends in a restart
  bool ok = load_staged_menu();
  mcu_hw_usb_burst_end();
  mcu_hw_guard(false);          // nothing feeds it from here on
  mcu_hw_usb_resume();
  return ok;
}

bool mcu_hw_core_load(const sw_request_t *request, sw_try_t attempt) {
  bool server = attempt == SW_TRY_SERVER;
  // the slow, proven way after a failure (the first try keeps a "BENCH" setting)
  if(attempt != SW_TRY_FIRST) usb_jtag_burst_setting = 1;
  usb_jtag_retried = attempt != SW_TRY_FIRST;
  // a connected pad shares the radio with a download that feeds the FPGA: only
  // switched off, and on again after, once a download with it on has failed
  bool radio_off = (server || request->kind == SW_LOAD_HTTP) &&
                   attempt != SW_TRY_FIRST;
#ifdef ENABLE_BLUETOOTH
  if(radio_off) bluetooth_stop();
#endif
  mcu_hw_guard_feed();
  mcu_hw_jtag_clear_xfer_error();
  // a load keeps the processor busy: leave room for the network and the rest
  vTaskPrioritySet(NULL, configMAX_PRIORITIES - 10);
  bool ok = false;
  if(server)
    ok = gowin_upload_core_http(request->url);
  else switch(request->kind) {
    case SW_LOAD_HTTP:
      ok = gowin_upload_core_http(request->url);
      break;
    case SW_LOAD_STAGED: {
      cs_io_t io = {0};
      ok = mcu_hw_core_store_flash(&io) && cs_holds(&io, request->key, request->size) &&
           gowin_upload_core_memory(cs_data(&io), request->size);
    } break;
    case SW_LOAD_FILE:
      ok = gowin_upload_core(request->path);
      break;
    case SW_LOAD_FLASH:
      // the menu in the flash; if that does not start, the staged copy of the
      // card's, if the slot holds it
      if(attempt == SW_TRY_FIRST) {
        ok = gowin_fpga_restart();
        if(ok) menu_note_load(MU_FROM_FLASH, NULL);
      } else {
        menu_note_flash_failed();       // cleared if it starts after all
        ok = load_staged_menu();
        if(!ok && (ok = gowin_fpga_restart())) menu_note_load(MU_FROM_FLASH, NULL);
      }
      break;
    case SW_WRITE_MENU:
      ok = write_menu(request, attempt);
      break;
    case SW_LOAD_NONE:
      ok = true;
      break;
  }
  if(ok && (server || (request->kind != SW_LOAD_FLASH && request->kind != SW_WRITE_MENU)))
    menu_note_request(request, server);
  vTaskPrioritySet(NULL, CONFIG_MAX_PRIORITY - 1);
  mcu_hw_usb_burst_end();
  usb_jtag_burst_setting = USB_BURST_DEFAULT;
#ifdef ENABLE_BLUETOOTH
  if(radio_off) bluetooth_start();
#else
  (void)radio_off;
#endif
  return ok;
}

void mcu_hw_tcp_close(void) {
#ifdef ENABLE_WIFI
  if(network_status & NETWORK_STATUS_TCP_CONNECTED) {
    lwip_begin();
    tcp_close(tcp_pcb);
    lwip_end();
    network_status &= ~NETWORK_STATUS_TCP_CONNECTED;
  }
#endif
}

// only with the reports shut out (the session is closed)
void mcu_hw_hid_session_reset(void) {
  for(int i = 0; i < MAX_HID_DEVICES; i++)
    if(hid_device[i].dev_addr != 0xff)
      hid_state_reset(&hid_device[i].rep, &hid_device[i].state);
  for(int i = 0; i < MAX_XBOX_DEVICES; i++) {
    xbox_state[i].state = 0;
    xbox_state[i].state_btn_extra = 0;
    xbox_state[i].state_x = 0;
    xbox_state[i].state_y = 0;
  }
#ifdef ENABLE_BLUETOOTH
  bluetooth_session_reset();
#endif
}
#endif // ENABLE_CORE_SWITCH

// "Tang Loader": the loader is what the FPGA's own flash holds, so going back to
// it is a restart of the chip, with no network and nothing to transfer. Only if
// the chip does not come up is the loader fetched and loaded like any core.
void mcu_hw_restart_loader(const char *url) {
#if defined(ENABLE_JTAG) && defined(USE_USB_JTAG)
  debugf("Restarting the FPGA from flash");
  vTaskDelete(com_task_handle);
  com_task_handle = NULL;
  gpio_set_irq_enabled(SPI_IRQ_PIN, GPIO_IRQ_LEVEL_LOW, false);
  vTaskDelete(pio_usb_task_handle);
  pio_usb_task_handle = NULL;

  if(!gowin_fpga_restart()) {
#ifdef ENABLE_BLUETOOTH
    bluetooth_stop();
#endif
    if(usb_load_retry(gowin_upload_core_http(url)))
      gowin_upload_core_http(url);
  }
  mcu_hw_reset();
#else
  mcu_hw_upload_core_http(url);
#endif
}
