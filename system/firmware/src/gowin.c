/*
  gowin.c

*/


#include <string.h>   // for memXXX()

#include "gowin.h"
#include "../debug.h"
#include "../jtag.h"
#include "../spi.h"     // for freetos includes
#if defined(ENABLE_JTAG) && defined(USE_USB_JTAG)
#include "menu_flash.h"
#include "jtag_spi.h"
#include "core_store.h"
#endif

#ifdef ENABLE_JTAG
#include <ff.h>
#include <stdio.h>
#include <stdarg.h>

// idcode is stored globally so the FPGA routines can address the right FPGA
static uint32_t idcode = 0;

#if defined(PICO_RP2040) || defined(PICO_RP2350)
// A core-load attempt deliberately tears down the USB host task before
// calling into this file (see mcu_hw_upload_core()), so logging to a
// file on the same USB stick being read from doesn't work - the
// filesystem write needs the exact USB stack that's just been
// stopped. Log into RAM that survives mcu_hw_reset()'s soft reset
// instead (a real power cycle still clears it, a soft reset doesn't),
// and let the OSD show it on the next boot via gowin_get_jtag_log().
#include "pico/platform/sections.h"
#define JTAG_LOG_SIZE 768
static char __uninitialized_ram(jtag_log_buf)[JTAG_LOG_SIZE];
static uint32_t __uninitialized_ram(jtag_log_used);
#define JTAG_LOG_MAGIC 0x4a4c4f47 // "JLOG"
static uint32_t __uninitialized_ram(jtag_log_magic);

// kept over the restart that follows every load, for the About page
static uint32_t __uninitialized_ram(idcode_seen);
static uint32_t __uninitialized_ram(idcode_seen_check);
uint32_t gowin_idcode(void) {
  return idcode_seen_check == ~idcode_seen ? idcode_seen : 0;
}

static void jtag_log_reset(void) {
  jtag_log_used = 0;
  jtag_log_buf[0] = '\0';
  jtag_log_magic = JTAG_LOG_MAGIC;
}

static void jtag_log(const char *fmt, ...) {
  // the magic check alone isn't a sufficient guard: __uninitialized_ram
  // content on a true cold power-on is indeterminate, so jtag_log_magic
  // could coincidentally already equal JTAG_LOG_MAGIC while
  // jtag_log_used holds garbage > JTAG_LOG_SIZE-1. Without also
  // bounding jtag_log_used here, "remain" below would underflow (it's
  // unsigned) into a huge value and the memcpy would write out of
  // bounds of jtag_log_buf, on an MCU with no memory protection.
  if(jtag_log_magic != JTAG_LOG_MAGIC || jtag_log_used >= JTAG_LOG_SIZE - 1) jtag_log_reset();

  char buf[160];
  va_list ap;
  va_start(ap, fmt);
  int n = vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  if(n < 0) return;
  // vsnprintf returns the length it would have written if buf were
  // big enough, not the truncated length actually written - clamp
  // before using it to size a copy out of buf, or a long enough
  // format string would read past its end
  size_t n_in_buf = (size_t)n < sizeof(buf) - 1 ? (size_t)n : sizeof(buf) - 1;

  size_t remain = JTAG_LOG_SIZE - jtag_log_used - 1; // leave room for '\0'
  size_t add = n_in_buf < remain ? n_in_buf : remain;
  if(add > 0) {
    memcpy(jtag_log_buf + jtag_log_used, buf, add);
    jtag_log_used += add;
  }
  if(jtag_log_used < JTAG_LOG_SIZE - 1) {
    jtag_log_buf[jtag_log_used++] = '\n';
  }
  jtag_log_buf[jtag_log_used] = '\0';
}

// Called from the OSD "Show JTAG Log" menu entry. Returns NULL if
// nothing has been logged since the last power cycle.
const char *gowin_get_jtag_log(void) {
  if(jtag_log_magic != JTAG_LOG_MAGIC) return NULL;
  return jtag_log_buf;
}

void gowin_jtag_log(const char *fmt, ...) {
  char buf[128];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);
  jtag_log("%s", buf);
}
#else
// Appends a line to /usb/jtag_log.txt, so a core-load attempt can be
// diagnosed without a debug UART wired up. Appends rather than
// truncates, so repeated attempts accumulate in one file instead of
// overwriting each other.
static void jtag_log(const char *fmt, ...) {
  char buf[160];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, sizeof(buf), fmt, ap);
  va_end(ap);

  FIL logf;
  if(f_open(&logf, "/usb/jtag_log.txt", FA_WRITE | FA_OPEN_APPEND) == FR_OK) {
    UINT bw;
    f_write(&logf, buf, strlen(buf), &bw);
    f_write(&logf, "\r\n", 2, &bw);
    f_close(&logf);
  }
}

const char *gowin_get_jtag_log(void) {
  return NULL; // not supported on this platform
}

static void jtag_log_reset(void) {}
#endif // PICO_RP2040 || PICO_RP2350

static void gowin_printStatusReg(uint32_t status) {
    if (status & GOWIN_STATUS_CRC_ERROR)            gowin_debugf("Bit 0: CRC ERROR detected");
    if (status & GOWIN_STATUS_BAD_COMMAND)          gowin_debugf("Bit 1: Bad command received");
    if (status & GOWIN_STATUS_ID_VERIFY_FAILED)     gowin_debugf("Bit 2: ID verification failed");
    if (status & GOWIN_STATUS_TIMEOUT)              gowin_debugf("Bit 3: Timeout occurred");
    if (status & GOWIN_STATUS_AUTO_BOOT_2ND_FAIL)   gowin_debugf("Bit 4: Auto boot 2nd failed");
    if (status & GOWIN_STATUS_MEMORY_ERASE)         gowin_debugf("Bit 5: Memory erase in progress");
    if (status & GOWIN_STATUS_PREAMBLE)             gowin_debugf("Bit 6: Preamble detected");
    if (status & GOWIN_STATUS_SYSTEM_EDIT_MODE)     gowin_debugf("Bit 7: System edit mode active");
    if (status & GOWIN_STATUS_PRG_SPIFLASH_DIRECT)  gowin_debugf("Bit 8: Programming SPI flash directly");
    if (status & GOWIN_STATUS_AUTO_BOOT_1ST_FAILED) gowin_debugf("Bit 9: Auto boot 1st failed");
    if (status & GOWIN_STATUS_NON_JTAG_CNF_ACTIVE)  gowin_debugf("Bit 10: Non-JTAG configuration active");
    if (status & GOWIN_STATUS_BYPASS)               gowin_debugf("Bit 11: Bypass mode enabled");
    if (status & GOWIN_STATUS_I2C_SRAM_F)           gowin_debugf("Bit 12: I2C_SRAM_F");
    if (status & GOWIN_STATUS_DONE_FINAL)           gowin_debugf("Bit 13: Done final");
    if (status & GOWIN_STATUS_SECURITY_FINAL)       gowin_debugf("Bit 14: Security final");
    if (status & GOWIN_STATUS_ENCRYPTED_FORMAT)     gowin_debugf("Bit 15: ENCRYPTED_FORMAT");
    if (status & GOWIN_STATUS_KEY_IS_RIGHT)         gowin_debugf("Bit 16: KEY_IS_RIGHT");
    if (status & GOWIN_STATUS_SSPI_MODE)            gowin_debugf("Bit 17: SSPI_MODE");
    if (status & GOWIN_STATUS_SER_CRC_DONE)         gowin_debugf("Bit 18: Serial CRC done");
    if (status & GOWIN_STATUS_SER_CRC_ERR)          gowin_debugf("Bit 19: Serial CRC error");
    if (status & GOWIN_STATUS_SER_ECC_CORR)         gowin_debugf("Bit 20: ECC corrected");
    if (status & GOWIN_STATUS_SER_ECC_UNCORR)       gowin_debugf("Bit 21: ECC uncorrectable");
    if (status & GOWIN_STATUS_SER_RUNNING)          gowin_debugf("Bit 22: Serial running");
    if (status & GOWIN_STATUS_CPU_BUS_WIDTH_0)      gowin_debugf("Bit 23: CPU_BUS_WIDTH_0");
    if (status & GOWIN_STATUS_CPU_BUS_WIDTH_1)      gowin_debugf("Bit 24: CPU_BUS_WIDTH_1");
#ifndef TANG_MEGA138KPRO
    if (status & GOWIN_STATUS_SYNC_DET_TERY_0)      gowin_debugf("Bit 25: SYNC_DET_TERY_0");
    if (status & GOWIN_STATUS_SYNC_DET_TERY_1)      gowin_debugf("Bit 26: SYNC_DET_TERY_1");
    if (status & GOWIN_STATUS_DECOMP_FAIL)          gowin_debugf("Bit 27: Decompression failed");
    if (status & GOWIN_STATUS_MFG_DONE)             gowin_debugf("Bit 28: Manufacturing done");
    if (status & GOWIN_STATUS_INIT)                 gowin_debugf("Bit 29: Initialization complete");
    if (status & GOWIN_STATUS_WAKEUP)               gowin_debugf("Bit 30: Wakeup signal");
    if (status & GOWIN_STATUS_AUTO_ERASE)           gowin_debugf("Bit 31: Auto erase enabled");
#endif
}

static uint32_t gowin_readStatusReg(void) {
  uint32_t status = jtag_command_u08_read32(GOWIN_COMMAND_STATUS);
  // gowin_printStatusReg(status);
  return status;
}

static void gowin_gw2a_force_state(void) {
  /* undocumented sequence but required when
   * flash failure
   */
  uint32_t state =  gowin_readStatusReg();
  if ((state & GOWIN_STATUS_CRC_ERROR) == 0)
    return;
  jtag_command_u08(GOWIN_COMMAND_CONFIG_DISABLE);
  jtag_command_u08(0);
  jtag_command_u08_read32(GOWIN_COMMAND_IDCODE);
  state = gowin_readStatusReg();
  jtag_command_u08(GOWIN_COMMAND_CONFIG_DISABLE);
  jtag_command_u08(0);
  state = gowin_readStatusReg();
  jtag_command_u08_read32(GOWIN_COMMAND_IDCODE);
  jtag_command_u08(GOWIN_COMMAND_CONFIG_ENABLE);
  jtag_command_u08(GOWIN_COMMAND_CONFIG_DISABLE);
  jtag_command_u08(GOWIN_COMMAND_NOOP);
  jtag_command_u08_read32(GOWIN_COMMAND_IDCODE);
  jtag_command_u08(GOWIN_COMMAND_NOOP);
  jtag_command_u08_read32(GOWIN_COMMAND_IDCODE);
}

static bool gowin_pollFlag(uint32_t mask, uint32_t value) {
  uint32_t status;
  int timeout = 0;
  do {
    status = gowin_readStatusReg();
    if (timeout == 1000){  // TODO: was 100000000
      gowin_debugf("pollFlag(): timeout");
      gowin_printStatusReg(status);
      return false;
    }
    timeout++;
  } while ((status & mask) != value);
  
  return true;
}

static bool gowin_enableCfg(void) {
  jtag_command_u08(GOWIN_COMMAND_CONFIG_ENABLE);
  return gowin_pollFlag(GOWIN_STATUS_SYSTEM_EDIT_MODE, GOWIN_STATUS_SYSTEM_EDIT_MODE);
}

static bool gowin_disableCfg(void) {
  jtag_command_u08(GOWIN_COMMAND_CONFIG_DISABLE);
  jtag_command_u08(GOWIN_COMMAND_NOOP);
  return gowin_pollFlag(GOWIN_STATUS_SYSTEM_EDIT_MODE, 0);
}

// prepare SRAM upload
static bool gowin_eraseSRAM(void) {
  uint32_t status;
  jtag_command_u08_read32(GOWIN_COMMAND_USERCODE);

  // Clearing if failed loading
  status = gowin_readStatusReg();

  if ((idcode == IDCODE_GW5AST138)||(idcode == IDCODE_GW5A25)) {
    if ((status & GOWIN_STATUS_DONE_FINAL) == 0) {
      gowin_debugf("FPGA REINIT");
      jtag_command_u08(GOWIN_COMMAND_REINIT);
      jtag_clk_us(10000);
    }
  }
  // mandatory for GW5A to avoid SRAM clear errors
  if ((idcode == IDCODE_GW5AT60) || (idcode == IDCODE_GW5AST138) || (idcode == IDCODE_GW5A25)) {
      gowin_debugf("FPGA REINIT");
      jtag_command_u08(GOWIN_COMMAND_REINIT);
      jtag_clk_us(10000);
    }

  // Clearing Status Code Errors
  if (idcode != IDCODE_GW2AR18) {
    status = gowin_readStatusReg();
    bool auto_boot_2nd_fail = (status & GOWIN_STATUS_AUTO_BOOT_2ND_FAIL) == GOWIN_STATUS_AUTO_BOOT_2ND_FAIL;
    bool is_timeout = (status & GOWIN_STATUS_TIMEOUT) == GOWIN_STATUS_TIMEOUT;
    bool bad_cmd = (status & GOWIN_STATUS_BAD_COMMAND) == GOWIN_STATUS_BAD_COMMAND;
    bool id_verify_failed = (status & GOWIN_STATUS_ID_VERIFY_FAILED) ==  GOWIN_STATUS_ID_VERIFY_FAILED;
    if (is_timeout || auto_boot_2nd_fail || bad_cmd || id_verify_failed) {
    gowin_debugf("Clearing status errors by FPGA RELOAD");
    gowin_printStatusReg(status);
    jtag_command_u08(GOWIN_COMMAND_NOOP);
    jtag_command_u08(GOWIN_COMMAND_CONFIG_ENABLE);
    jtag_command_u08(GOWIN_COMMAND_RECONFIG);
    jtag_command_u08(GOWIN_COMMAND_NOOP);
    jtag_clk_us(100000);
    jtag_command_u08(GOWIN_COMMAND_CONFIG_DISABLE);
    jtag_command_u08(GOWIN_COMMAND_NOOP);
    jtag_clk_us(100000);
    }
  }

  if(idcode == IDCODE_GW2AR18) {
    gowin_gw2a_force_state();

    if(!gowin_enableCfg()) {
      status = gowin_readStatusReg();
      gowin_printStatusReg(status);
      gowin_debugf("Failed to enable config");
      return false;
     }
  } else {
      jtag_command_u08(GOWIN_COMMAND_CONFIG_ENABLE);
      // no status polling !
   }

  jtag_command_u08(GOWIN_COMMAND_ERASE_SRAM);
  jtag_command_u08(GOWIN_COMMAND_NOOP);
  jtag_clk_us(10000); // wait for erase to complete
#ifdef TANG_MEGA138KPRO
  jtag_clk_us(40000);
#endif

  if(!gowin_pollFlag(GOWIN_STATUS_MEMORY_ERASE, GOWIN_STATUS_MEMORY_ERASE)) {
    status = gowin_readStatusReg();
    gowin_printStatusReg(status);
    gowin_debugf("Failed to trigger SRAM erase");
    return false;
  }

  jtag_command_u08(GOWIN_COMMAND_XFER_DONE);
  jtag_command_u08(GOWIN_COMMAND_NOOP);
  if(!gowin_disableCfg()) {
    status = gowin_readStatusReg();
    gowin_printStatusReg(status);
    gowin_debugf("Failed to disable config");
    return false;
  }

  return true;
}

static void gowin_writeSRAM_prepare(void) {
  jtag_command_u08(GOWIN_COMMAND_CONFIG_ENABLE); // config enable

  /* UG704 3.4.3 */
  jtag_command_u08(GOWIN_COMMAND_INIT_ADDR); // address initialize

  /* 2.2.6.4 */
  jtag_command_u08(GOWIN_COMMAND_XFER_WRITE); // transfer configuration data

  /* finally enter shift DR state */
  jtag_enter_shiftDR();
}

#ifndef MCU_HW_JTAG_GPIO_OUT_MODE
static void gowin_writeSRAM_transfer(uint8_t *data, uint16_t len, bool last) {
  jtag_shiftDR_part(data, NULL, 8*len, last);
}
#endif

static bool gowin_writeSRAM_postproc(__attribute__((unused)) uint32_t checksum) {
  jtag_command_u08(GOWIN_COMMAND_CONFIG_DISABLE);
  jtag_command_u08(GOWIN_COMMAND_NOOP);

  uint32_t status_reg = gowin_readStatusReg();
  status_reg = gowin_readStatusReg(); // read twice to get updated status
  jtag_log("status=%lx", (unsigned long)status_reg);
  if(!(status_reg & GOWIN_STATUS_DONE_FINAL)) {
    gowin_printStatusReg(status_reg);
    fatal_debugf("Failed to write SRAM");
    return false;
  }
  uint32_t usercode = jtag_command_u08_read32(GOWIN_COMMAND_USERCODE);
  gowin_debugf("SRAM successfully written, Usercode=0x%08lx", usercode);
  return true;
}

void gowin_fpgaReset(void) {
    gowin_debugf("FPGA RECONFIG");

    jtag_command_u08(GOWIN_COMMAND_RECONFIG);
    jtag_command_u08(GOWIN_COMMAND_NOOP);
    jtag_clk_us(100000);
}

static inline uint8_t reverse_byte(uint8_t byte) {
  byte = ((byte & 0x55) << 1) | ((byte & 0xaa) >> 1);
  byte = ((byte & 0x33) << 2) | ((byte & 0xcc) >> 2);
  return ((byte & 0x0f) << 4) | ((byte & 0xf0) >> 4);
}

static bool gowin_open(void) {
  idcode = jtag_open();
  gowin_debugf("FPGA detected: %08lx", idcode);
#ifdef USE_USB_JTAG
  if(idcode && idcode != 0xffffffff) {
    idcode_seen = idcode;
    idcode_seen_check = ~idcode;
  }
#endif

  return(idcode == IDCODE_GW2AR18  || 
         idcode == IDCODE_GW5AT60  || 
         idcode == IDCODE_GW5A25  ||
         idcode == IDCODE_GW5AST138);
}

// try to open "core.bin" on the sd card and try to transfer it via JTAG to
// the FPGA
#ifdef USE_USB_JTAG
// Progress of the current load, kept across a reboot (not a power cycle) so
// that a failed or hung load can still be examined afterwards.
#define LOAD_NOTE_MAGIC 0x10ad4e07u
static char __uninitialized_ram(load_note)[96];
static uint32_t __uninitialized_ram(load_note_magic);
// set when the last load went through completely, cleared as one begins
#define LOAD_OK_MAGIC 0x600dc07eu
static uint32_t __uninitialized_ram(load_succeeded);

static void load_progress(const char *phase, uint32_t sent) {
  unsigned long us[4];
  load_succeeded = 0;
  mcu_hw_usb_burst_alive();
  mcu_hw_usb_burst_stats(us);
  snprintf(load_note, sizeof(load_note), "last b=%u %s sent=%lu ack=%lu nak=%lu oth=%lu",
           usb_jtag_burst_setting, phase, (unsigned long)sent, us[0], us[1], us[2]);
  load_note_magic = LOAD_NOTE_MAGIC;
}

// ---- the FPGA's own flash, only to bring it back to plain reads ------------
//
// A core that reads the flash in "continuous read" mode leaves the chip taking
// whatever comes next as an address, so the FPGA cannot then start itself from
// it. The chip is reached over JTAG the way openFPGALoader does it for this
// FPGA: with the SRAM erased (so the core lets go of the pins), instruction 0x16,
// and from Exit2-DR each pass through Shift-DR is one selection of the chip, bits
// going out least significant first. Nothing here writes: the only things sent
// are ones (which end continuous read), "release power down" and "read the ID".
static void gowin_flash_transfer(uint8_t *out, uint8_t *in, uint16_t bytes) {
  jtag_command_u08(GOWIN_COMMAND_TRANSFER_SPI);
  mcu_hw_jtag_tms(1, 0b10101, 5);             // Run-Test/Idle to Exit2-DR
  mcu_hw_jtag_tms(1, 0b0, 1);                 // to Shift-DR
  jtag_shiftDR_part(out, in, 8 * bytes, true);  // and back to Run-Test/Idle
}

static void gowin_flash_to_plain_reads(void) {
  static uint8_t ones[2] = { 0xff, 0xff };
  static uint8_t wake[1] = { 0xd5 };          // command 0xAB, bits reversed
  static uint8_t ask[5] = { 0xf9, 0, 0, 0, 0 };   // command 0x9F, bits reversed
  uint8_t answer[5] = { 0 }, id[3];
  gowin_flash_transfer(ones, NULL, sizeof(ones));
  gowin_flash_transfer(wake, NULL, sizeof(wake));
  jtag_clk_us(100);                           // the chip needs a moment to wake
  gowin_flash_transfer(ask, answer, sizeof(ask));
  // the answer arrives one bit late
  for(int i = 0; i < 3; i++)
    id[i] = reverse_byte(answer[i+1] >> 1) | (answer[i+2] & 1);
  // for the log: a sensible ID shows that the chip is hearing and answering
  jtag_log("flash id %02x %02x %02x", id[0], id[1], id[2]);
}

void gowin_fpga_recover(void) {
  // A core that loaded completely but does not answer the companion protocol
  // is running all the same: reloading the FPGA from flash would break it.
  if(load_succeeded == LOAD_OK_MAGIC) {
    jtag_log("recover: the last load succeeded, leaving that core running");
    return;
  }
  if(gowin_open()) {
    if(gowin_eraseSRAM()) gowin_flash_to_plain_reads();
    gowin_fpgaReset();
    jtag_log("recover: RECONFIG sent");
  } else
    jtag_log("recover: FPGA not found");
  jtag_close();
  if(load_note_magic == LOAD_NOTE_MAGIC) {
    load_note[sizeof(load_note)-1] = 0;
    jtag_log("%s", load_note);
  }
}

// true while a core loaded over JTAG (or started from flash) stands, answering
// the companion protocol or not
bool gowin_load_stands(void) { return load_succeeded == LOAD_OK_MAGIC; }

// the core that was loaded counts for nothing: after a restart the recovery
// above loads the FPGA from flash again
void gowin_forget_load(void) { load_succeeded = 0; }

// Has the FPGA configure itself again from its own flash, which holds the Tang
// Loader. True when it reports that it has done so.
bool gowin_fpga_restart(void) {
  jtag_log_reset();
  load_succeeded = 0;
  bool done = false;
  if(gowin_open()) {
    if(gowin_eraseSRAM()) gowin_flash_to_plain_reads();
    else jtag_log("restart: erase failed");
    gowin_fpgaReset();
    vTaskDelay(pdMS_TO_TICKS(500));   // from flash it takes well under that
    gowin_readStatusReg();            // read twice to get the updated status
    uint32_t status = gowin_readStatusReg();
    jtag_log("restart: status=%lx", (unsigned long)status);
    done = (status & GOWIN_STATUS_DONE_FINAL) != 0;
    if(done) load_succeeded = LOAD_OK_MAGIC;   // see gowin_fpga_recover()
  } else
    jtag_log("restart: FPGA not found");
  jtag_close();
  return done;
}

void gowin_erase_only(void) {
  jtag_log_reset();
  if(gowin_open()) jtag_log("erase test: %s", gowin_eraseSRAM() ? "erased" : "erase failed");
  jtag_close();
}

// ---- the menu in the FPGA's flash (menu_flash.h, jtag_spi.h) ----------------
//
// With the SRAM erased, as above, the flash is the JTAG port's to use. Only
// menu_flash.c decides what is sent that changes it.

static bool pipe_write(__attribute__((unused)) void *ctx, const uint8_t *data, int length) {
  return mcu_hw_jtag_raw_write(data, length);
}
static bool pipe_read(__attribute__((unused)) void *ctx, uint8_t *data, int length) {
  return mcu_hw_jtag_raw_read(data, length);
}
static const jspi_pipe_t flash_pipe = { NULL, pipe_write, pipe_read };

static bool chip_write(__attribute__((unused)) void *ctx, const uint8_t *command, int length,
                       const uint8_t *data, int data_length) {
  return jspi_write(&flash_pipe, command, length, data, data_length);
}
static bool chip_read(__attribute__((unused)) void *ctx, const uint8_t *command, int length,
                      uint8_t *into, int in_length) {
  return jspi_read(&flash_pipe, command, length, into, in_length);
}
static void chip_delay(__attribute__((unused)) void *ctx, __attribute__((unused)) uint32_t us) {
  vTaskDelay(1);        // all that is asked for is shorter; others get a turn
}
static uint32_t chip_ms(__attribute__((unused)) void *ctx) {
  return (uint32_t)(xTaskGetTickCount() * portTICK_PERIOD_MS);
}
static void chip_progress(__attribute__((unused)) void *ctx, int percent) {
  static int said;
  // a long job: both watchdogs must hear of it, and the rest get a turn
  mcu_hw_guard_feed();
  mcu_hw_usb_burst_alive();
  vTaskDelay(1);
  if(percent / 10 != said) {
    said = percent / 10;
    jtag_log("menu flash %d%%", percent);
  }
}

int gowin_menu_flash_write(const uint8_t *image, uint32_t size, uint32_t crc,
                           uint32_t head_crc) {
  static const mf_io_t chip = { NULL, chip_write, chip_read, chip_delay, chip_ms,
                                chip_progress };
  jtag_log_reset();
  // before the running core is touched
  if(!mf_image_ok(image, size) || cs_crc32(0, image, size) != crc) return MF_BAD_IMAGE;
  load_succeeded = 0;           // see gowin_fpga_recover()
  mcu_hw_jtag_clear_xfer_error();
  mf_result_t result = MF_NO_LINK;
  // (a core still running would have the flash's pins)
  if(gowin_open() && idcode == IDCODE_GW2AR18 && gowin_eraseSRAM() &&
     !(gowin_readStatusReg() & GOWIN_STATUS_DONE_FINAL) &&
     mcu_hw_jtag_last_xfer_ok())
    result = mf_write(&chip, image, size, crc, head_crc);
  jtag_log("menu flash: %s", mf_result_text(result));
  jtag_close();
  mcu_hw_jtag_clear_xfer_error();
  return result;
}
#endif

static bool gowin_upload_core_bin(const char *name) {
  jtag_log_reset();
#ifdef USE_USB_JTAG
  load_succeeded = 0;           // see gowin_fpga_recover()
  mcu_hw_jtag_clear_xfer_error();
#endif
  jtag_log("load %s", name);

  // get file size
  FILINFO fno;
  if (f_stat(name, &fno) != FR_OK) {
    gowin_debugf("Unable to determine length of %s", name);
    jtag_log("f_stat failed");
    return false;
  }
  jtag_log("size=%lu", (unsigned long)fno.fsize);

  // try to open core.bin
  FIL fil;
  if(f_open(&fil, name, FA_OPEN_EXISTING | FA_READ) != FR_OK) {
    gowin_debugf("Opening %s failed", name);
    jtag_log("f_open failed");
    return false;
  }

  if(!gowin_open()) {
    gowin_debugf("FPGA not detected");
    jtag_log("open fail idc=%lx", (unsigned long)idcode);
    jtag_close();
    f_close(&fil);
    return false;
  }
  jtag_log("open OK idc=%lx", (unsigned long)idcode);
#ifdef USE_USB_JTAG
  // clear again here, not just at the top of this function: an
  // earlier transient USB hiccup during gowin_open()'s own identify
  // reads (tolerated fine, since gowin_open() still returned true)
  // must not cause the later mcu_hw_jtag_last_xfer_ok() check after
  // the real bitstream transfer to report a false failure
  mcu_hw_jtag_clear_xfer_error();
#endif

  // measure total download time
  TickType_t ticks = xTaskGetTickCount();

  gowin_debugf("=== Erase SRAM ===");
  if(!gowin_eraseSRAM()) {
    gowin_debugf("Failed to erase SRAM");
    jtag_log("eraseSRAM failed");
    jtag_close();
    f_close(&fil);
    return false;
  }
  jtag_log("eraseSRAM OK");

  if (idcode == IDCODE_GW5AST138) {
    gowin_debugf("=== 2nd Erase SRAM ===");
    if(!gowin_eraseSRAM()) {
      gowin_debugf("Failed to erase SRAM");
      jtag_log("2nd eraseSRAM failed");
      jtag_close();
      f_close(&fil);
      return false;
    }
    jtag_log("2nd eraseSRAM OK");
  }
 
  gowin_debugf("=== Load SRAM ===");
  gowin_writeSRAM_prepare();
#ifdef USE_USB_JTAG
  mcu_hw_usb_burst_begin();
#endif
    
  FRESULT fr;
  // bigger chunks only for the USB-JTAG transport specifically (see
  // the matching comment in ftdi_host.h) - every other transport/
  // platform sharing this file (GPIO-bitbang, bl616) is untouched,
  // since this change was made and committed without being able to
  // test it live on any of them. Literal 4096 here, not a shared
  // macro: gowin.c deliberately doesn't include any rp2040/tusb_ftdi
  // header, so ftdi_host.h's CFG_TUH_FTDI_EP_BUFSIZE isn't visible -
  // if that constant changes, update this literal to match.
#ifdef USE_USB_JTAG
  uint8_t buffer[4096];
#else
  uint8_t buffer[512];
#endif
  UINT bytesRead;
  uint32_t total = 0;

#ifdef MCU_HW_JTAG_GPIO_OUT_MODE
  mcu_hw_jtag_enter_gpio_out_mode();
#endif
  
  do {
    if((fr = f_read(&fil, buffer, sizeof(buffer), &bytesRead)) == FR_OK) {
      total += bytesRead;

#ifndef MCU_HW_JTAG_GPIO_OUT_MODE
      for(UINT i=0;i<bytesRead;i++) buffer[i] = reverse_byte(buffer[i]);
      gowin_writeSRAM_transfer(buffer, bytesRead, total >= fno.fsize);
#ifdef USE_USB_JTAG
      load_progress("data", total);
#endif
#else
      mcu_hw_jtag_writeTDI_msb_first_gpio_out_mode(buffer, bytesRead, total >= fno.fsize);
#endif
    }
    // bytesRead is checked here too: f_read() returns FR_OK with
    // bytesRead==0 at EOF, which is not itself an error code. Without
    // this check, a short/stalled read before total reaches fno.fsize
    // (e.g. a USB-MSC hiccup) would leave fr==FR_OK forever and this
    // loop would spin with no progress and no way out. Every other
    // transfer loop in this file (see gowin_upload_core_fs() below)
    // already guards against this the same way.
  } while(fr == FR_OK && bytesRead && total < fno.fsize);

#ifdef MCU_HW_JTAG_GPIO_OUT_MODE
  mcu_hw_jtag_exit_gpio_out_mode();

  // send TMS 1/0 to return into RUN-TEST/IDLE
  mcu_hw_jtag_tms(1, 0b01, 2);    // normally this happens in gowin_writeSRAM_transfer/jtag_shiftDR_part
#endif

  if(fr != FR_OK || total < fno.fsize) {
    fatal_debugf("Binary download failed after %lu of %lu bytes", total, (unsigned long)fno.fsize);
    jtag_log("xfer fail fr=%d n=%lu", fr, total);
    jtag_close();
    f_close(&fil);
    return false;
  }
#ifdef USE_USB_JTAG
  load_progress("postproc", total);
  mcu_hw_usb_burst_end();
#endif
  jtag_log("xfer OK n=%lu", total);

  // don't set checksum
  if(!gowin_writeSRAM_postproc(0xffffffff)) {
    // postproc already logged the specific status register failure;
    // this was previously ignored here, so a silently-failed write
    // (DONE_FINAL never set) was reported back to the caller as a
    // success anyway - the companion would then do its normal
    // "core changed" reboot/resync even though the FPGA's
    // configuration never actually took effect
    jtag_log("postproc FAILED");
    jtag_close();
    f_close(&fil);
    return false;
  }
  jtag_log("postproc OK");

#ifdef USE_USB_JTAG
  // Checked here, after postproc (not right after the transfer loop):
  // f_read()/total completing normally, and even postproc's own
  // DONE_FINAL check passing, only means the file was read correctly
  // and the status register happened to read back a plausible value -
  // neither says whether every USB transfer along the way (including
  // postproc's own status-register read) actually succeeded. A
  // dropped USB transfer anywhere in that whole sequence must not be
  // reported as a clean success.
  if(!mcu_hw_jtag_last_xfer_ok()) {
    jtag_log("USB JTAG xfer error during upload");
    mcu_hw_jtag_clear_xfer_error();
    jtag_close();
    f_close(&fil);
    return false;
  }
#endif

  gowin_debugf("Read %lu bytes", total);

  ticks = xTaskGetTickCount() - ticks;
  gowin_debugf("Download time: %lu.%03lu seconds", ticks/1000, ticks%1000);
#ifdef USE_USB_JTAG
  {
    unsigned long us[4];
    mcu_hw_usb_burst_stats(us);
    jtag_log("b=%u r=%u ack=%lu nak=%lu oth=%lu fr=%lu", usb_jtag_burst_setting,
             usb_jtag_retried, us[0], us[1], us[2], us[3]);
  }
#endif
  jtag_log("done %lu.%03lus", ticks/1000, ticks%1000);
#ifdef USE_USB_JTAG
  load_succeeded = LOAD_OK_MAGIC;
#endif

  jtag_close();
  f_close(&fil);

  return true;
}

#if defined(PICO_RP2040) || defined(PICO_RP2350)
// Streams a core file from a webserver on the local network straight
// into the same JTAG upload pipeline as gowin_upload_core_bin(),
// instead of requiring it on a USB stick/SD card first. Streamed, not
// buffered - these files are several MB, far more than this MCU's
// free RAM.
// every load starts a fresh log
static void load_begins(const char *what) {
  jtag_log_reset();
#ifdef USE_USB_JTAG
  load_succeeded = 0;           // see gowin_fpga_recover()
  mcu_hw_jtag_clear_xfer_error();
#endif
  jtag_log("load %s", what);
}

// Loads "fsize" bytes of a core, taken piece by piece from "read", into the
// FPGA over JTAG.
static bool gowin_upload_stream(int (*read)(void *, uint8_t *, int), void *source,
                                uint32_t fsize) {
  jtag_log("size=%lu", (unsigned long)fsize);

  if(!gowin_open()) {
    gowin_debugf("FPGA not detected");
    jtag_log("open fail idc=%lx", (unsigned long)idcode);
    jtag_close();
    return false;
  }
  jtag_log("open OK idc=%lx", (unsigned long)idcode);
#ifdef USE_USB_JTAG
  // see the matching comment in gowin_upload_core_bin()
  mcu_hw_jtag_clear_xfer_error();
#endif

  TickType_t ticks = xTaskGetTickCount();

  gowin_debugf("=== Erase SRAM ===");
  if(!gowin_eraseSRAM()) {
    gowin_debugf("Failed to erase SRAM");
    jtag_log("eraseSRAM failed");
    jtag_close();
    return false;
  }
  jtag_log("eraseSRAM OK");

  if (idcode == IDCODE_GW5AST138) {
    gowin_debugf("=== 2nd Erase SRAM ===");
    if(!gowin_eraseSRAM()) {
      gowin_debugf("Failed to erase SRAM");
      jtag_log("2nd eraseSRAM failed");
      jtag_close();
      return false;
    }
    jtag_log("2nd eraseSRAM OK");
  }

  gowin_debugf("=== Load SRAM ===");
  gowin_writeSRAM_prepare();
#ifdef USE_USB_JTAG
  mcu_hw_usb_burst_begin();
#endif

  // see the matching comment in gowin_upload_core_bin() above - same
  // USE_USB_JTAG-only sizing and same reason for a literal instead of
  // referencing CFG_TUH_FTDI_EP_BUFSIZE directly
#ifdef USE_USB_JTAG
  uint8_t buffer[4096];
#else
  uint8_t buffer[512];
#endif
  uint32_t total = 0;
  int n;

  do {
    int want = (int)(fsize - total) < (int)sizeof(buffer) ? (int)(fsize - total) : (int)sizeof(buffer);
    n = read(source, buffer, want);
    if(n > 0) {
      total += (uint32_t)n;
      for(int i = 0; i < n; i++) buffer[i] = reverse_byte(buffer[i]);
      gowin_writeSRAM_transfer(buffer, (uint16_t)n, total >= fsize);
#ifdef USE_USB_JTAG
      load_progress("data", total);
#endif

      // Research (design notes) traced the "large HTTP
      // core kills WiFi" bug to this loop never yielding for the
      // whole transfer, which can run for minutes on a multi-MB
      // core - long enough to apparently starve the much
      // lower-priority WiFi/lwIP task on this single-core scheduler.
      // One tick per chunk (now up to 4096 bytes - see the buffer
      // size above) adds well under 2s total even for the largest
      // files, negligible next to a multi-minute transfer, but
      // guarantees WiFi/lwIP actually gets scheduled regularly.
      // Deliberately not added to the tighter per-USB-packet polling
      // loop in ftdi_host.c instead - that one's timing-sensitive
      // enough that an extra delay there risks breaking USB JTAG
      // transfers themselves, a worse outcome than the bug it would
      // be trying to fix.
      vTaskDelay(1);
    }
    // a clean connection close before fsize bytes have arrived (n==0)
    // or a socket error (n<0) both end the loop the same way a short
    // f_read() does in gowin_upload_core_bin() - the check below
    // catches it
  } while(n > 0 && total < fsize);

  if(n < 0 || total < fsize) {
    fatal_debugf("Core transfer failed after %lu of %lu bytes", total, (unsigned long)fsize);
    jtag_log("xfer fail n=%lu", total);
    jtag_close();
    return false;
  }
#ifdef USE_USB_JTAG
  load_progress("postproc", total);
  mcu_hw_usb_burst_end();
#endif
  jtag_log("xfer OK n=%lu", total);

  if(!gowin_writeSRAM_postproc(0xffffffff)) {
    jtag_log("postproc FAILED");
    jtag_close();
    return false;
  }
  jtag_log("postproc OK");

#ifdef USE_USB_JTAG
  if(!mcu_hw_jtag_last_xfer_ok()) {
    jtag_log("USB JTAG xfer error during upload");
    mcu_hw_jtag_clear_xfer_error();
    jtag_close();
    return false;
  }
#endif

  gowin_debugf("Read %lu bytes", total);

  ticks = xTaskGetTickCount() - ticks;
  gowin_debugf("Download time: %lu.%03lu seconds", ticks/1000, ticks%1000);
#ifdef USE_USB_JTAG
  {
    unsigned long us[4];
    mcu_hw_usb_burst_stats(us);
    jtag_log("b=%u r=%u ack=%lu nak=%lu oth=%lu fr=%lu", usb_jtag_burst_setting,
             usb_jtag_retried, us[0], us[1], us[2], us[3]);
  }
#endif
  jtag_log("done %lu.%03lus", ticks/1000, ticks%1000);
#ifdef USE_USB_JTAG
  load_succeeded = LOAD_OK_MAGIC;
#endif

  jtag_close();

  return true;
}

static int read_http(void *http, uint8_t *buffer, int want) {
  return mcu_hw_http_get_read(http, buffer, want);
}

bool gowin_upload_core_http(const char *url) {
  load_begins(url);
  void *http = NULL;
  uint32_t fsize = 0;
  if(!mcu_hw_http_get_open(url, &http, &fsize)) {
    gowin_debugf("HTTP GET %s failed", url);
    jtag_log("http open failed");
    return false;
  }
  bool ok = gowin_upload_stream(read_http, http, fsize);
  mcu_hw_http_get_close(http);
  return ok;
}

typedef struct { const uint8_t *at; uint32_t left; } memory_source_t;

static int read_memory(void *source, uint8_t *buffer, int want) {
  memory_source_t *m = source;
  uint32_t n = (uint32_t)want < m->left ? (uint32_t)want : m->left;
  memcpy(buffer, m->at, n);
  m->at += n;
  m->left -= n;
  return (int)n;
}

// a core already in memory: the copy staged in the Pico's flash (core_store.h)
bool gowin_upload_core_memory(const uint8_t *data, uint32_t size) {
  load_begins("staged copy");
  memory_source_t m = { data, size };
  return gowin_upload_stream(read_memory, &m, size);
}
#endif // PICO_RP2040 || PICO_RP2350

// try to open on the sd card and try to transfer it via JTAG into the FPGA
static bool gowin_upload_core_fs(const char *name) {
  jtag_log_reset();
#ifdef USE_USB_JTAG
  load_succeeded = 0;           // see gowin_fpga_recover()
  mcu_hw_jtag_clear_xfer_error();
#endif
  jtag_log("load %s", name);

  // try to open core.fs
  FIL fil;
  if(f_open(&fil, name, FA_OPEN_EXISTING | FA_READ) != FR_OK) {
    gowin_debugf("%s not found", name);
    jtag_log("f_open failed");
    return false;
  }
    
  // transmit core via JTAG
  if(!gowin_open()) {
    gowin_debugf("FPGA not detected");
    jtag_log("open fail idc=%lx", (unsigned long)idcode);
    jtag_close();
    f_close(&fil);
    return false;
  }
  jtag_log("open OK idc=%lx", (unsigned long)idcode);
#ifdef USE_USB_JTAG
  // clear again here, not just at the top of this function: an
  // earlier transient USB hiccup during gowin_open()'s own identify
  // reads (tolerated fine, since gowin_open() still returned true)
  // must not cause the later mcu_hw_jtag_last_xfer_ok() check after
  // the real bitstream transfer to report a false failure
  mcu_hw_jtag_clear_xfer_error();
#endif

  // measure total download time
  TickType_t ticks = xTaskGetTickCount();

  gowin_debugf("=== Erase SRAM ===");
  if(!gowin_eraseSRAM()) {
    gowin_debugf("Failed to erase SRAM");
    jtag_log("eraseSRAM failed");
    jtag_close();
    f_close(&fil);
    return false;
  }
  jtag_log("eraseSRAM OK");
  
  gowin_debugf("=== Load SRAM ===");
  gowin_writeSRAM_prepare();
  
  // =================== parse the fs file =================
  // these are rather huge (>7MB for the GW2AR-18) and mainly contain
  // ASCII encoded binary data with some text header
  uint8_t buffer[128];
  UINT bytesRead;
  FRESULT fr;
  uint32_t total = 0;
  bool header_done = false;
  bool parse_error = false;
  uint16_t used = 0;
  
  // --------- parse the .fs header -----------
  do {
    if((fr = f_read(&fil, buffer+used, sizeof(buffer)-used, &bytesRead)) == FR_OK) {
      total += bytesRead;
      
      // check if the line starts with a binary digit
      if(buffer[0] == '0' || buffer[0] == '1') {
	gowin_debugf("header done");
	used += bytesRead;
	header_done = true;
      } else {
	// the buffer should start with "//" and there should be a newline in this buffer
	if(buffer[0] != '/' || buffer[1] != '/')
	  parse_error = true;
	else {	    
	  uint8_t *nl = memchr(buffer, '\n', sizeof(buffer));
	  if(!nl) parse_error = true;  // that would not happen with a valid fs file
	  else {
	    // there's a complete header line in the buffer. Terminate it
	    *nl = '\0';
	    // line may have DOS line endings. In that case terminate earlier
	    if(*(nl-1) == '\r') *(nl-1) = '\0';
	    
	    gowin_debugf("header: %s", buffer);
	    
	    // shift unused part of buffer down
	    memmove(buffer, nl+1, sizeof(buffer)-(nl-buffer+1));
	    used = sizeof(buffer)-(nl-buffer+1);
	  }
	}	    
      }
    }
  } while(fr == FR_OK && bytesRead && !header_done && !parse_error);
  
  // TODO: check header values to e.g. make sure the bitstream is for the
  // correct FPGA type
    
  if(fr != FR_OK || !header_done || parse_error) {
    gowin_debugf("Header parsing failed");
    jtag_log("hdr parse fail fr=%d", fr);
    jtag_close();
    f_close(&fil);
    return false;
  }
  
  // --------- parse the .fs binary data -----------
  
  gowin_debugf("Parsing and uploading binary bitstream");
    
  uint8_t data[512];  // one line holds up to 430 bytes
  uint8_t byte = 0, bit = 0;
  uint32_t total_data = 0, line_data = 0;
  uint16_t line = 0;
  
#ifdef MCU_HW_JTAG_GPIO_OUT_MODE
  mcu_hw_jtag_enter_gpio_out_mode();
#endif
  
  do {
    // collect all 0/1 bits
    for(int i=0;i<used && !parse_error;i++) {
      if(buffer[i] == '0' || buffer[i] == '1') {
#ifdef MCU_HW_JTAG_GPIO_OUT_MODE
	// in gpio out mode the bit order is different
	byte = (byte << 1)|((buffer[i] == '1')?1:0);
#else
	byte = (byte >> 1)|((buffer[i] == '1')?0x80:0);
#endif
	
	bit = (bit+1)&7;
	if(!bit) {
	  // got a complete byte
	  data[line_data++] = byte;
	  total_data++;
	  byte = 0;
	}
      } else {
	// the digits should always come in multiple of 8
	if(bit) {
	  fatal_debugf("incomplete byte");
	  parse_error = true;
	} else if(buffer[i] == '\n') {
	  
	  // gowin_debugf("line %d: %ld (total %ld, used %d)", line, line_data, total_data, used);
	  // hexdump(data, line_data);
#ifndef MCU_HW_JTAG_GPIO_OUT_MODE  
	  gowin_writeSRAM_transfer(data, line_data, line>100 && line_data == 2);
#else
	  mcu_hw_jtag_writeTDI_msb_first_gpio_out_mode(data, line_data, line>100 && line_data == 2);
#endif

	  line_data = 0;
	  line++;
#ifdef USE_USB_JTAG
	  // a long file: keep the watchdog over a change of core quiet
	  mcu_hw_usb_burst_alive();
#endif
	}
      }
    }
    
    if(!parse_error) {
      // refill the buffer
      if((fr = f_read(&fil, buffer, sizeof(buffer), &bytesRead)) == FR_OK) {
	total += bytesRead;
	used = bytesRead;
      }
    }
  } while(fr == FR_OK && bytesRead && !parse_error);
  
#ifdef MCU_HW_JTAG_GPIO_OUT_MODE
  mcu_hw_jtag_exit_gpio_out_mode();

  // send TMS 1/0 to return into RUN-TEST/IDLE
  mcu_hw_jtag_tms(1, 0b01, 2);    // normally this happens in gowin_writeSRAM_transfer/jtag_shiftDR_part
#endif
  
  if((fr != FR_OK) || parse_error) {
    fatal_debugf("Binary download failed after %lu bytes", total);
    jtag_log("xfer fail fr=%d pe=%d", fr, parse_error);
    jtag_close();
    f_close(&fil);
    return false;
  }
  
  gowin_debugf("Total data transferred: %ld bytes", total_data);

  // TODO: Figure out where the checksum is supposed to come from. The checksum openFPGAloader
  // downloads is not the one mentioned in the .fs header.
  if(!gowin_writeSRAM_postproc(0xffffffff)) {
    // same bug as gowin_upload_core_bin() had: a silently-failed write
    // (DONE_FINAL never set) must not be reported back as success
    jtag_log("postproc FAILED");
    jtag_close();
    f_close(&fil);
    return false;
  }
  jtag_log("postproc OK");

#ifdef USE_USB_JTAG
  // checked after postproc, not right after the transfer loop - see
  // the equivalent comment in gowin_upload_core_bin()
  if(!mcu_hw_jtag_last_xfer_ok()) {
    jtag_log("USB JTAG xfer error during upload");
    mcu_hw_jtag_clear_xfer_error();
    jtag_close();
    f_close(&fil);
    return false;
  }
#endif

  gowin_debugf("Read %lu bytes", total);
  
  ticks = xTaskGetTickCount() - ticks;
  gowin_debugf("Download time: %lu.%03lu seconds", ticks/1000, ticks%1000);
  
  jtag_close();
  f_close(&fil);
  return true;
}

bool gowin_upload_core(const char *name) {
  if(strcasecmp(name + strlen(name) - 4, ".bin") == 0)
    return gowin_upload_core_bin(name);

  if(strcasecmp(name + strlen(name) - 3, ".fs") == 0)
    return gowin_upload_core_fs(name);
    
  gowin_debugf("Unknown file type");
  return false;
}

#endif // ENABLE_JTAG
