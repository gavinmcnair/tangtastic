/*
  core_store.h

  Cores live on the SD card. The card is only reachable through the core that is
  running, and loading another erases it, so the wanted core is first copied
  into one slot of the Pico's own flash and loaded from there.

  No platform code here: the caller supplies the card and the flash, and the
  Mac test (system/tests/core_store) stands in for both.
*/
#ifndef CORE_STORE_H
#define CORE_STORE_H

#include <stdbool.h>
#include <stdint.h>

// One slot, above the firmware (which may grow to here) and below the
// Bluetooth key storage at the end of the 4 MB. Offsets into the flash.
#define CS_SLOT_OFFSET   0x300000u
#define CS_SLOT_SIZE     0x0E0000u
#define CS_SECTOR        4096u      // smallest piece the flash erases
#define CS_BLOCK         65536u     // erased in one go, much faster
#define CS_PAGE          256u       // smallest piece it programs
// the last sector says what the slot holds; written last
#define CS_HEADER_OFFSET (CS_SLOT_OFFSET + CS_SLOT_SIZE - CS_SECTOR)
#define CS_MAX_CORE      (CS_SLOT_SIZE - CS_SECTOR)
#define CS_KEY           160        // which core, which version

typedef struct {
  void *ctx;
  // the next bytes of the core from the card; 0 or less means it failed
  int (*read)(void *ctx, uint8_t *into, int want);
  // offset and length are whole sectors, inside the slot
  bool (*erase)(void *ctx, uint32_t offset, uint32_t length);
  // offset and length are whole pages, inside the slot, erased before
  bool (*program)(void *ctx, uint32_t offset, const uint8_t *from, uint32_t length);
  // where the flash at an offset can be read
  const uint8_t *(*flash)(void *ctx, uint32_t offset);
} cs_io_t;

// zlib's CRC32, continued from "crc" (start with 0)
uint32_t cs_crc32(uint32_t crc, const uint8_t *data, uint32_t length);

// true when the slot holds this very core, undamaged
bool cs_holds(const cs_io_t *io, const char *key, uint32_t size);

// what the slot holds, if it holds anything undamaged: the key (CS_KEY bytes)
// and the size
bool cs_peek(const cs_io_t *io, char *key, uint32_t *size);

// copies a core of "size" bytes into the slot and reads it back. On any failure
// the slot is left saying it holds nothing.
bool cs_stage(const cs_io_t *io, const char *key, uint32_t size);

// the core in the slot, good after cs_holds() or cs_stage()
static inline const uint8_t *cs_data(const cs_io_t *io) {
  return io->flash(io->ctx, CS_SLOT_OFFSET);
}

#endif // CORE_STORE_H
