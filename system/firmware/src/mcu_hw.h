#ifndef MCU_HW_H
#define MCU_HW_H

#include <stdbool.h>
#include <stdint.h>

#define LOGO "\r\n\r\n\033[1;33m"\
"       __  __ _ ____ _____ _\r\n"\
"      |  \\/  (_) ___|_   _| | ___\r\n"\
"      | |\\/| | \\___ \\ | | | |/ o_)\r\n"\
"      |_|  |_|_|____/ |_| |_|\\___|\033[0m\r\n"\
"      \033[1;36mhttp://github.com/MiSTle-Dev\033[0m\r\n"

void mcu_hw_init(void);
void mcu_hw_main_loop(void);

void mcu_hw_irq_ack(void);
void mcu_hw_reset(void);

// HW SPI interface
void mcu_hw_spi_begin(void);
unsigned char mcu_hw_spi_tx_u08(unsigned char b);
#ifdef MCU_HW_SPI_FAST
// The 512 data bytes of a sector can go faster than everything else on the link
// (commands, addresses and status stay as they were). Off until asked for.
#define MCU_HW_SPI_HZ 12000000u
extern unsigned mcu_hw_spi_data_hz;     // the link's clock for those bytes
extern unsigned mcu_hw_spi_read_gap;    // pause after each byte read, in Pico
                                        // clocks; 0: a function call per byte
void mcu_hw_spi_data(int on);
// the faster settings, while the menu core is the one loaded (the only core they
// have been tried with); a no-op after the SPI command has set its own
void mcu_hw_spi_menu(bool menu);
// false: the bytes did not all arrive
bool mcu_hw_spi_read(uint8_t *into, int n);
#endif
#ifdef MCU_HW_SPI_BULK
// 0 while any other core is loaded, else a number that changes with each load
// of the menu core (sdc_bulk.h asks that core once what it can do)
unsigned mcu_hw_spi_menu_epoch(void);
// waits, letting other tasks run
void mcu_hw_sleep_us(uint32_t us);
#endif
#ifdef MCU_HW_SPI_BLOCK
// n bytes towards the FPGA, the answers dropped; between begin and end. False:
// they did not all leave
bool mcu_hw_spi_write(const uint8_t *from, int n);
#endif
void mcu_hw_spi_end(void);

bool mcu_hw_hid_present(void);
void mcu_hw_usb_sector_read(void *buffer, int sector, int count);
void mcu_hw_upload_core(char *name);
bool mcu_hw_usb_msc_present(void);

// received a byte via the io port (e.g. rs232 from core)
void mcu_hw_port_byte(unsigned char);

// command line wifi interface for use with AT commands
void mcu_hw_wifi_scan(void);
// whether there is a network connection now
bool mcu_hw_network_up(void);
// the server has been tried once: Bluetooth may start
void mcu_hw_network_settled(void);
bool mcu_hw_wifi_connect(char *ssid, char *key);
// the name of the network last joined, "" if none (RP2040/RP2350 only)
const char *mcu_hw_wifi_name(void);
void mcu_hw_tcp_connect(char *ip, int port);
void mcu_hw_tcp_disconnect(void);
bool mcu_hw_tcp_data(unsigned char byte);

// more generic wifi interface for use within companion itself
typedef struct mcu_hw_scan_result_S {
  char *ssid;
  struct mcu_hw_scan_result_S *next;
} mcu_hw_scan_result_t;
typedef void (*mcu_hw_wifi_scan_cb_func)(mcu_hw_scan_result_t *);
char mcu_hw_wifi_scan_start(mcu_hw_wifi_scan_cb_func);

// some boards provide a connection to the FPGAs JTAG interface
#ifdef TANG_CONSOLE60K
#define PIN_TF_SDIO_SEL GPIO_PIN_16
#define DIRECT_SDC_SUPPORTED
#endif
#if defined(M0S_DOCK)||defined(TANG_CONSOLE60K)||defined(TANG_NANO20K)||defined(TANG_NANO20K_V3923)||defined(TANG_MEGA138KPRO)||defined(TANG_MEGA60K)||defined(TANG_PRIMER25K)||defined(AIM62_12F)
void mcu_hw_jtag_set_pins(uint8_t dir, uint8_t data);
uint8_t mcu_hw_jtag_tms(uint8_t tdi, uint8_t data, int len);
void mcu_hw_jtag_data(uint8_t *txd, uint8_t *rxd, int len);
void mcu_hw_fpga_reconfig(bool state);
bool mcu_hw_jtag_is_active(void);
void mcu_hw_jtag_toggleClk(uint32_t);
void mcu_hw_jtag_set_clock(uint32_t);
void jtag_writeTDI_msb_first_gpio_out_mode(uint8_t *tx, unsigned int bytes, bool end);
void jtag_enter_gpio_out_mode(void); 
void jtag_exit_gpio_out_mode(void);
void mcu_hw_wifi_auto_connect(void);

// the BL616 based platforms implement custom JTAG routines for fast bulk transfers
#define MCU_HW_JTAG_GPIO_OUT_MODE
void mcu_hw_jtag_enter_gpio_out_mode(void);
void mcu_hw_jtag_exit_gpio_out_mode(void);
void mcu_hw_jtag_writeTDI_msb_first_gpio_out_mode(uint8_t *tx, unsigned int bytes, bool end);

// this board also has the ability to boot the FPGA from SD card
#define ENABLE_JTAG
#define FPGA_BOOT_TIMEOUT 5000    // give FPGA 5 seconds to boot

#elif defined (MISTLE_BOARD)
#if MISTLE_BOARD == 2
// WS2040ZERO
void mcu_hw_jtag_set_pins(uint8_t dir, uint8_t data);
uint8_t mcu_hw_jtag_tms(uint8_t tdi, uint8_t data, int len);
void mcu_hw_jtag_data(uint8_t *txd, uint8_t *rxd, int len);
void mcu_hw_fpga_reconfig(bool state);
bool mcu_hw_jtag_is_active(void);
void mcu_hw_jtag_toggleClk(uint32_t);
void mcu_hw_jtag_set_clock(uint32_t);
#define ENABLE_JTAG
#define FPGA_BOOT_TIMEOUT 5000    /* give FPGA 5 seconds to boot */
#endif

#if MISTLE_BOARD == 4 || MISTLE_BOARD == 6
#include "sdio.h"
// currently only the Dev20k
void mcu_hw_jtag_set_pins(uint8_t dir, uint8_t data);
uint8_t mcu_hw_jtag_tms(uint8_t tdi, uint8_t data, int len);
void mcu_hw_jtag_data(uint8_t *txd, uint8_t *rxd, int len);
void mcu_hw_fpga_reconfig(bool state);
bool mcu_hw_jtag_is_active(void);
void mcu_hw_jtag_toggleClk(uint32_t);
void mcu_hw_jtag_set_clock(uint32_t);

// this board also has the ability to boot the FPGA from SD card
#include "sdio.h"
#define DIRECT_SDC_SUPPORTED
#define ENABLE_JTAG
#define FPGA_BOOT_TIMEOUT 5000    // give FPGA 5 seconds to boot

// give file system driver in sdio.c access to the local sdio sd card
#define SDIO_DIRECT_READ   sdio_sector_read
#define SDIO_DIRECT_WRITE  sdio_sector_write
#elif MISTLE_BOARD == 5
// MiSTeryShield PiPico + TN20k + Rework JTAG
void mcu_hw_jtag_set_pins(uint8_t dir, uint8_t data);
uint8_t mcu_hw_jtag_tms(uint8_t tdi, uint8_t data, int len);
void mcu_hw_jtag_data(uint8_t *txd, uint8_t *rxd, int len);
void mcu_hw_fpga_reconfig(bool state);
bool mcu_hw_jtag_is_active(void);
void mcu_hw_jtag_toggleClk(uint32_t);
void mcu_hw_jtag_set_clock(uint32_t);

#ifdef USE_USB_JTAG
// USB bulk transfers (unlike GPIO bit-banging) can genuinely fail
// mid-stream (NAK/stall/timeout) without that being visible in
// mcu_hw_jtag_data()'s void return - gowin.c checks this after an
// upload's transfer loop, in addition to the existing DONE_FINAL
// status check, so a dropped USB transfer isn't silently treated as
// a successful upload.
bool mcu_hw_jtag_last_xfer_ok(void);
// MPSSE commands to the bridge as they are, and its answer (jtag_spi.h)
bool mcu_hw_jtag_raw_write(const uint8_t *data, int length);
bool mcu_hw_jtag_raw_read(uint8_t *data, int length);
void mcu_hw_guard_feed(void);

// cores kept on the card and staged in the Pico's flash before loading
#define ENABLE_CORE_STORE
#include "core_store.h"
// fills in the flash half of "io"; false if this firmware reaches into the slot
bool mcu_hw_core_store_flash(cs_io_t *io);
// waits (up to "ms") for the JTAG link to the Tang, which takes a moment after a start
bool mcu_hw_jtag_wait(uint32_t ms);
// if set, told after each piece of a download to a file how far it has got
extern void (*mcu_hw_download_progress)(uint32_t done, uint32_t total);
// loads the staged core and restarts; fetches "url" instead if that fails
void mcu_hw_upload_core_staged(const uint8_t *data, uint32_t size, const char *url);
// the server's date for a file opened with mcu_hw_http_get_open()
const char *mcu_hw_http_get_modified(void *ctx);
// choosing a Wi-Fi network (wifi_setup.h) on the loader's settings page
#include "wifi_setup.h"
bool mcu_hw_wifi_setup_page(ls_line_t line, void *context, uint8_t action);
bool mcu_hw_wifi_off(void);     // disconnected from the menu
// the server's login (sent to it alone), the owner's own certificate (NULL:
// none), and why the last request failed (rp2040/http_client.h)
void mcu_hw_http_login(const char *url, const char *user, const char *password);
void mcu_hw_http_ca(const char *pem);
const char *mcu_hw_http_error(void);
bool mcu_hw_http_clock(const char *url);        // http_clock_fetch()
// the hardware's part of the About page
void mcu_hw_about(ls_line_t line, void *context);
// something that happened, kept with its time since power on for DLSTATS (the
// first few dozen only): for seeing where a start's time goes
void boot_note(const char *format, ...) __attribute__((format(printf, 1, 2)));

// Multi-packet USB mode for the bitstream transfer (see pio_usb_host.c).
// begin() applies usb_jtag_burst_setting and clears the counters, end()
// returns to one packet per frame, stats() reads ACK/NAK/other/frames.
extern volatile uint8_t usb_jtag_burst_setting;
extern volatile uint8_t usb_jtag_retried;  // set when a failed load is being retried
void mcu_hw_usb_burst_begin(void);
void mcu_hw_usb_burst_end(void);
void mcu_hw_usb_burst_alive(void);  // feeds the hang watchdog during a load
void mcu_hw_erase_test(void);       // "BENCH 0": empty the FPGA, then reboot
void mcu_hw_usb_burst_stats(unsigned long stats[4]);
void mcu_hw_jtag_clear_xfer_error(void);
#endif

#include "core_switch.h"
#ifdef ENABLE_CORE_SWITCH
// ---- changing the core without a restart (session.c) ----
// SPI to the core and its interrupt. While down, nothing is sent and every
// answer reads as zero.
void mcu_hw_core_link(bool up);
bool mcu_hw_core_link_up(void);
// Parks the USB host task, at a point where it holds nothing; the caller then
// runs the USB host itself, as a load does. False if the task would not.
bool mcu_hw_usb_park(void);
void mcu_hw_usb_resume(void);
// the link to the Tang may be gone: flash was written, or the bridge is missing
bool mcu_hw_link_suspect(void);
// restarts the USB host and waits for the bridge (USB task parked)
bool mcu_hw_link_restart(void);
// one attempt at loading what the request names (USB task parked)
bool mcu_hw_core_load(const sw_request_t *request, sw_try_t attempt);
// the watchdog over a change: restarts the machine if nothing feeds it
void mcu_hw_guard(bool on);
// loads the staged copy of the menu, for an FPGA that has none after power on
bool mcu_hw_recover_menu(void);
void mcu_hw_tcp_close(void);
void mcu_hw_hid_session_reset(void);
#else
static inline bool mcu_hw_core_link_up(void) { return true; }
#endif

#if defined(PICO_RP2040) || defined(PICO_RP2350)
// Lets the OSD "Reboot to BOOTSEL" dev entry (see menu.c) drop
// straight into the UF2 mass-storage bootloader without a physical
// BOOTSEL button press - speeds up the flash/test iteration cycle
// during firmware development. Implemented in rp2040/mcu_hw.c only.
void mcu_hw_reboot_bootsel(void);

// Thin wrappers around rp2040/http_client.h so gowin.c (platform-
// agnostic, like the rest of this file's API) can stream a core file
// from a webserver on the local network the same way it streams one
// from a FatFS file, without including an rp2040-specific header
// itself. *ctx_out is an opaque handle - the only thing gowin.c does
// with it is pass it back into the read/close calls.
bool mcu_hw_http_get_open(const char *url, void **ctx_out, uint32_t *size_out);
int mcu_hw_http_get_read(void *ctx, uint8_t *buf, int maxlen);
void mcu_hw_http_get_close(void *ctx);

// Same teardown/upload/reboot sequence as mcu_hw_upload_core(), for
// a core streamed from a webserver instead of a USB stick/SD card.
void mcu_hw_upload_core_http(const char *url);
// back to the loader in the FPGA's flash; url is loaded if that does not start
void mcu_hw_restart_loader(const char *url);

// Which step mcu_hw_http_download_to_file() got to before failing (or
// HTTP_DL_OK). Exists so a caller can show something more useful than
// "it failed" on-screen without needing a working debug-log channel -
// came up after a run where neither the UART-only debugf() output nor
// the network telnet log mirror were reachable for diagnosing exactly
// this kind of failure.
typedef enum {
  HTTP_DL_OK = 0,
  HTTP_DL_ERR_HTTP_OPEN,   // mcu_hw_http_get_open() failed (network/server)
  HTTP_DL_ERR_FILE_OPEN,   // f_open() of local_path failed (storage/mount)
  HTTP_DL_ERR_HTTP_READ,   // mid-transfer read from the HTTP body failed
  HTTP_DL_ERR_FILE_WRITE,  // mid-transfer f_write() to local_path failed
  HTTP_DL_ERR_FILE_RENAME, // UNUSED since 2026-11-24: the temp-file download
                           // was removed (f_rename fails on this hardware).
                           // It meant: body written to the temp file in
                           // full, but swapping it in as local_path failed -
                           // the OLD local_path (if any) is left untouched;
                           // the temp file is removed. Kept distinct from
                           // the other codes rather than overloaded, since
                           // "the download itself failed" and "the download
                           // succeeded but couldn't be installed" call for
                           // different retries.
} http_download_result_t;

// Asked while a download's bytes arrive (if set): true gives it up
extern bool (*mcu_hw_download_cancel)(void);
// told what each read from the network brought (if set)
extern void (*mcu_hw_download_taken)(int bytes);
// a download that should cost little (the music folder): never compressed, no
// writing task of its own, Wi-Fi power saving left on
extern bool mcu_hw_download_background;
// the size and date the server gives for a file, without its contents
// ("date": at least 40 bytes)
bool mcu_hw_http_head(const char *url, uint32_t *size, char *date);

// Downloads url to local_path (a path on whatever FatFS volume is
// mounted, e.g. "/usb/_cache/foo.adf") in chunks, never buffering the
// whole file - for ROM/disk images, which (unlike a core bitstream)
// need random-access reads during normal use, so they're downloaded
// once into local storage and served through the existing,
// unmodified sdc_image_open()/disk-serving path, rather than being
// streamed live. Leaves any partial file in place on failure
// (caller's responsibility to clean up/retry).
//
// 2026-11-24 (baseline-menu-architecture Stage A): when local_path is
// NOT currently mounted on any drive, the body is now written to a
// temporary sibling file first - pre-allocated as one contiguous run
// via FatFs f_expand() when possible, so the companion SPI protocol's
// existing DIRECT mode (sdc_image_open() -> SPI_SDC_DIRECT, see
// sdc.c) can engage for it later - and only swapped in over
// local_path, atomically, once every byte has arrived. A dropped
// connection or a card too fragmented for one contiguous run can
// therefore never truncate or corrupt an existing good file at
// local_path; at worst the old file is simply left as it was. When
// local_path IS currently mounted on some drive (checked internally;
// the signature is unchanged so every existing caller needs no
// change), this still writes straight into local_path exactly as
// before Stage A - renaming a file out from under a live mount was
// never exercised and isn't risked here.
http_download_result_t mcu_hw_http_download_to_file(const char *url, const char *local_path);
#endif

#define ENABLE_JTAG
#define FPGA_BOOT_TIMEOUT 5000    /* give FPGA 5 seconds to boot */
#endif

#endif

// no Wi-Fi power saving while a transfer runs: what release() is to be given
bool mcu_hw_wifi_hold(void);
void mcu_hw_wifi_release(bool held);

#endif // MCU_HW_H
