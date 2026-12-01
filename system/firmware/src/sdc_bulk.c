/*
  sdc_bulk.c - see sdc_bulk.h
*/

#include <string.h>

#include "spi.h"
#include "mcu_hw.h"
#include "sdc_bulk.h"

#define CMD_CAPS   0x20
#define CMD_RUN    0x21
#define CMD_GIVE   0x22
#define CMD_STATE  0x23
#define CMD_TAKE   0x24

enum { RUN_END = 0, RUN_WRITE = 1, RUN_FILL = 2, RUN_READ = 3 };

// STATE's first byte
#define STATE_MARK 0xb0
#define STATE_BUSY 0x04
#define STATE_DONE 0x02
#define STATE_FAILED 0x01

#define FREE_TIMEOUT_US    1000000u     // the card busy with the core
#define SECTOR_TIMEOUT_US  3000000u     // one buffer, or one sector, to come
#define RUN_TIMEOUT_US     6000000u     // from the last sector given to done
#define HELD_US               2000u     // the link kept while waiting, then
#define ASK_US                 250u     // given up this long between askings

sdc_bulk_stats_t sdc_bulk_stats;
bool sdc_bulk_wanted;           // off until switched on

static unsigned asked_epoch;
static bool answer;

static void begin(uint8_t command) {
  mcu_hw_spi_begin();
  mcu_hw_spi_tx_u08(SPI_TARGET_SDC);
  mcu_hw_spi_tx_u08(command);
}

bool sdc_bulk_usable(void) {
  if(!sdc_bulk_wanted || !mcu_hw_core_link_up()) return false;
  unsigned epoch = mcu_hw_spi_menu_epoch();
  if(!epoch) return false;              // not the menu core
  if(epoch != asked_epoch) {
    begin(CMD_CAPS);
    mcu_hw_spi_tx_u08(0);               // the answer to the command byte
    uint8_t a = mcu_hw_spi_tx_u08(0), b = mcu_hw_spi_tx_u08(0), c = mcu_hw_spi_tx_u08(0);
    mcu_hw_spi_end();
    answer = a == 0x5d && b == 0xb1 && c >= 1;
    asked_epoch = epoch;
  }
  return answer;
}

bool sdc_bulk_is_zero(const uint8_t *sector) {
  return !sector[0] && !memcmp(sector, sector + 1, 511);
}

// the card must be free of a request of the core, as for a single sector
static bool card_free(void) {
  uint64_t began = sdc_bulk_us();
  for(;;) {
    mcu_hw_spi_begin();
    mcu_hw_spi_tx_u08(SPI_TARGET_SDC);
    mcu_hw_spi_tx_u08(SPI_SDC_STATUS);
    uint8_t status = mcu_hw_spi_tx_u08(0);
    mcu_hw_spi_end();
    if(!(status & 0x02)) return mcu_hw_core_link_up();
    if(sdc_bulk_us() - began > FREE_TIMEOUT_US) return false;
    sdc_bulk_sleep(200);
  }
}

static void run_start(uint8_t mode, uint32_t sector, unsigned count) {
  begin(CMD_RUN);
  mcu_hw_spi_tx_u08(mode);
  mcu_hw_spi_tx_u08(sector >> 24);
  mcu_hw_spi_tx_u08(sector >> 16);
  mcu_hw_spi_tx_u08(sector >> 8);
  mcu_hw_spi_tx_u08(sector);
  mcu_hw_spi_tx_u08(count >> 8);
  mcu_hw_spi_tx_u08(count);
  mcu_hw_spi_end();
}

// the run's state and the sectors it has left; false if no answer was understood
static bool run_state(uint8_t *state, unsigned *left) {
  begin(CMD_STATE);
  mcu_hw_spi_tx_u08(0);
  uint8_t s = mcu_hw_spi_tx_u08(0), high = mcu_hw_spi_tx_u08(0), low = mcu_hw_spi_tx_u08(0);
  uint8_t crc = mcu_hw_spi_tx_u08(0);
  mcu_hw_spi_end();
  if((s & 0xf8) != STATE_MARK) return false;
  *state = s;
  *left = (unsigned)high << 8 | low;
  sdc_bulk_stats.card_crc_errors = crc;
  return true;
}

// ends a run, and waits until the card has finished with it
static void run_end(void) {
  run_start(RUN_END, 0, 0);
  uint64_t began = sdc_bulk_us();
  uint8_t state;
  unsigned left;
  while(mcu_hw_core_link_up() && run_state(&state, &left) && (state & STATE_BUSY) &&
        sdc_bulk_us() - began < RUN_TIMEOUT_US)
    sdc_bulk_sleep(200);
}

static bool run_failed(void) {
  run_end();
  sdc_bulk_stats.failed++;
  return false;
}

// waits for a run to be done, "each" the time one of its sectors may well take
static bool run_done(unsigned each) {
  uint64_t began = sdc_bulk_us();
  uint8_t state;
  unsigned left, last = 0xffffffffu;
  for(;;) {
    if(!run_state(&state, &left) || (state & STATE_FAILED)) return false;
    if(state & STATE_DONE) return !left;
    if(left != last) { last = left; began = sdc_bulk_us(); }
    else if(sdc_bulk_us() - began > RUN_TIMEOUT_US) return false;
    // sleep for most of what is left, so as not to ask all the time
    uint32_t us = left > 1 ? (left - 1) * each : 0;
    sdc_bulk_sleep(us < 30 ? 30 : us > 5000 ? 5000 : us);
  }
}

// asks (CMD_GIVE or CMD_TAKE, inside its selection) until "ready" is answered.
// A card may keep it waiting for hundreds of ms: after a moment the link is
// given up between askings, as others need it (the menu's sound), and the
// command given again, which the core allows until it has answered "ready".
static bool wait_for(uint8_t command, uint8_t ready, uint8_t not_yet) {
  uint64_t began = sdc_bulk_us(), held_since = began;
  for(unsigned asked = 0; ; asked++) {
    uint8_t r = mcu_hw_spi_tx_u08(0);
    if(r == ready) return true;
    if(r != not_yet) return false;      // 0xee, or nothing that makes sense
    if(asked >= 16) {
      uint64_t now = sdc_bulk_us();
      if(now - began > SECTOR_TIMEOUT_US || !mcu_hw_core_link_up()) return false;
      if(now - held_since > HELD_US) {
        mcu_hw_spi_end();
        sdc_bulk_sleep(ASK_US);
        begin(command);
        mcu_hw_spi_tx_u08(0);           // the answer to the command byte
        held_since = sdc_bulk_us();
      } else
        sdc_bulk_sleep(20);
    }
  }
}

bool sdc_bulk_write(uint32_t sector, const uint8_t *from, unsigned count) {
  if(!count || count > SDC_BULK_MOST || !card_free()) return false;
  uint64_t began = sdc_bulk_us();
  run_start(RUN_WRITE, sector, count);
  for(unsigned i = 0; i < count; i++) {
    begin(CMD_GIVE);
    mcu_hw_spi_tx_u08(0);               // the answer to the command byte
    if(!wait_for(CMD_GIVE, 0x5a, 0x00)) {
      mcu_hw_spi_end();
      return run_failed();
    }
    mcu_hw_spi_tx_u08(0xa5);
    mcu_hw_spi_data(1);
    bool whole = mcu_hw_spi_write(from + 512 * i, 512);
    mcu_hw_spi_data(0);
    mcu_hw_spi_end();
    if(!whole) return run_failed();
  }
  if(!run_done(100)) return run_failed();
  sdc_bulk_stats.runs_written++;
  sdc_bulk_stats.sectors_written += count;
  sdc_bulk_stats.write_us += sdc_bulk_us() - began;
  return true;
}

bool sdc_bulk_zero(uint32_t sector, unsigned count) {
  if(!count || count > SDC_BULK_MOST || !card_free()) return false;
  uint64_t began = sdc_bulk_us();
  run_start(RUN_FILL, sector, count);
  if(!run_done(60)) return run_failed();
  sdc_bulk_stats.runs_filled++;
  sdc_bulk_stats.sectors_filled += count;
  sdc_bulk_stats.fill_us += sdc_bulk_us() - began;
  return true;
}

bool sdc_bulk_read(uint32_t sector, uint8_t *into, unsigned count) {
  if(!count || count > SDC_BULK_MOST || !card_free()) return false;
  uint64_t began = sdc_bulk_us();
  run_start(RUN_READ, sector, count);
  for(unsigned i = 0; i < count; i++) {
    begin(CMD_TAKE);
    mcu_hw_spi_tx_u08(0);               // the answer to the command byte
    if(!wait_for(CMD_TAKE, 0x00, 0x01)) {
      mcu_hw_spi_end();
      return run_failed();
    }
    mcu_hw_spi_data(1);
    bool whole = mcu_hw_spi_read(into + 512 * i, 512);
    mcu_hw_spi_data(0);
    mcu_hw_spi_end();
    if(!whole) return run_failed();
  }
  // every sector taken: the card has read them all, and none failed
  uint8_t state;
  unsigned left;
  if(!run_state(&state, &left) || (state & STATE_FAILED) || left) return run_failed();
  sdc_bulk_stats.runs_read++;
  sdc_bulk_stats.sectors_read += count;
  sdc_bulk_stats.read_us += sdc_bulk_us() - began;
  return true;
}
