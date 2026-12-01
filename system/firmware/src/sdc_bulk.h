/*
  sdc_bulk.h - runs of sectors through the menu core (loader/rtl/sd_card.v,
  commands 0x20 to 0x24)

  The core takes several sectors for one card operation: their bytes follow one
  another while the card still stores the earlier ones, runs of zero sectors are
  written without any bytes at all, and reads come from a multiple block read.
  Only the menu core knows these commands, and is asked whether it does.

  No FreeRTOS or hardware here beyond mcu_hw.h's calls and the three below, so
  the Mac can test it against a model of the core (system/tests/bulk).
*/

#ifndef SDC_BULK_H
#define SDC_BULK_H

#include <stdbool.h>
#include <stdint.h>

// given by the caller (sdc.c on the board)
uint64_t sdc_bulk_us(void);                 // a clock
void sdc_bulk_sleep(uint32_t us);           // wait, letting other work go on

// the longest run given to the core at once
#define SDC_BULK_MOST 256u

typedef struct {
  uint32_t runs_written, sectors_written;
  uint32_t runs_filled, sectors_filled;
  uint32_t runs_read, sectors_read;
  uint64_t write_us, fill_us, read_us;
  uint32_t failed;              // runs given up: done again a sector at a time
  uint8_t card_crc_errors;      // blocks the core read with a wrong CRC
} sdc_bulk_stats_t;
extern sdc_bulk_stats_t sdc_bulk_stats;
extern bool sdc_bulk_wanted;    // off until switched on (command port "BULK 1")

// whether the core that is loaded takes runs (asked once per core)
bool sdc_bulk_usable(void);

// 1 to SDC_BULK_MOST sectors. True only when every sector has been done: written
// ones have been accepted by the card. On false the run has been ended and any
// part of it may or may not have happened.
bool sdc_bulk_write(uint32_t sector, const uint8_t *from, unsigned count);
bool sdc_bulk_zero(uint32_t sector, unsigned count);
bool sdc_bulk_read(uint32_t sector, uint8_t *into, unsigned count);

// whether 512 bytes are all zero
bool sdc_bulk_is_zero(const uint8_t *sector);

#endif
