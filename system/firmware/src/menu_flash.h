/*
  menu_flash.h

  Writes the menu into the first megabyte of the video board's flash, and
  nowhere else. Above that megabyte are the ROM
  files; nothing here can erase or program there.

  The order makes a half written image one that cannot start: the first sector
  goes first, everything but the first page is written and checked, then that
  page without the two bytes the chip looks for to know an image, and those two
  last.

  No platform code: mf_io_t supplies the chip.
*/
#ifndef MENU_FLASH_H
#define MENU_FLASH_H

#include <stdbool.h>
#include <stdint.h>

#define MF_BYTES      907418u       // a Gowin .bin for the GW2AR-18, exactly
#define MF_HEAD       4096u         // checked before anything is erased
#define MF_LIMIT      0x100000u     // nothing at or above this is ever changed
#define MF_SYNC_AT    22u           // where the two sync bytes are

typedef enum {
  MF_OK,
  // nothing was changed
  MF_BAD_IMAGE,         // not such a bitstream, or not the bytes asked for
  MF_NO_LINK,           // the chip could not be reached
  MF_BUSY,              // it stays busy
  MF_WRONG_CHIP,
  MF_PROTECTED,         // its protection bits are set (they are left so)
  MF_READ_MISMATCH,     // reading it does not give what the menu read
  MF_NOT_ERASED,        // the first sector did not erase
  // the image in the flash is no longer whole
  MF_ERASE_FAILED,
  MF_PROGRAM_FAILED,
  MF_VERIFY_FAILED
} mf_result_t;

#define MF_DAMAGED(result) ((result) >= MF_ERASE_FAILED)

typedef struct {
  void *ctx;
  // one selection of the chip: sends exactly this
  bool (*write)(void *ctx, const uint8_t *command, int length,
                const uint8_t *data, int data_length);
  // one selection: sends the command, receives (at most 4096 bytes)
  bool (*read)(void *ctx, const uint8_t *command, int length,
               uint8_t *into, int in_length);
  void (*delay_us)(void *ctx, uint32_t us);
  uint32_t (*ms)(void *ctx);
  // called often, from first to last: also keeps a watchdog quiet
  void (*progress)(void *ctx, int percent);     // may be NULL
} mf_io_t;

// a plain bitstream for this chip, of the one length
bool mf_image_ok(const uint8_t *image, uint32_t size);

// Writes the image (whose zlib CRC32 is "crc") at address 0 and checks it by
// reading it back. "head_crc" is the CRC32 of the first MF_HEAD bytes now in
// the flash, as the running menu read them: reading them here must agree.
// A pass that fails after erasing is tried once more.
mf_result_t mf_write(const mf_io_t *io, const uint8_t *image, uint32_t size,
                     uint32_t crc, uint32_t head_crc);

const char *mf_result_text(mf_result_t result);

#endif
