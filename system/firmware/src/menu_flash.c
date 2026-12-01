// see menu_flash.h
#include <stddef.h>
#include <string.h>
#include "menu_flash.h"
#include "core_store.h"         // cs_crc32

#define PAGE        256u
#define SECTOR      4096u
#define BLOCK       65536u

#define CMD_PROGRAM 0x02
#define CMD_READ    0x03
#define CMD_STATUS  0x05
#define CMD_ENABLE  0x06
#define CMD_SECTOR  0x20
#define CMD_STATUS2 0x35
#define CMD_ID      0x9f
#define CMD_WAKE    0xab
#define CMD_BLOCK   0xd8

#define STATUS_BUSY      0x01
#define STATUS_ENABLED   0x02
#define STATUS_PROTECT   0x7c   // BP0..BP4
#define STATUS2_COMPLEMENT 0x40

// generous against the data sheet's longest
#define WAIT_START_MS    5000
#define WAIT_SECTOR_MS   3000
#define WAIT_BLOCK_MS    8000
#define WAIT_PAGE_MS     500
// and a bound should the clock stand still
#define WAIT_POLLS       200000

static const uint8_t chip_id[3] = { 0x0b, 0x40, 0x17 };     // XTX, 8 MB

bool mf_image_ok(const uint8_t *image, uint32_t size) {
  // after the filling: the sync word, then "this is for device 0000081B"
  static const uint8_t start[10] =
    { 0xa5, 0xc3, 0x06, 0x00, 0x00, 0x00, 0x00, 0x00, 0x08, 0x1b };
  if(!image || size != MF_BYTES) return false;
  for(uint32_t i = 0; i < MF_SYNC_AT; i++)
    if(image[i] != 0xff) return false;
  return !memcmp(image + MF_SYNC_AT, start, sizeof(start));
}

const char *mf_result_text(mf_result_t r) {
  static const char *const text[] = {
    "WRITTEN", "NOT A MENU IMAGE", "NO LINK TO THE FLASH", "THE FLASH STAYS BUSY",
    "NOT THE EXPECTED FLASH", "THE FLASH IS PROTECTED", "THE FLASH DOES NOT READ TRUE",
    "THE FLASH WOULD NOT ERASE", "ERASING FAILED", "WRITING FAILED",
    "THE COPY DID NOT CHECK" };
  return (unsigned)r < sizeof(text) / sizeof(text[0]) ? text[r] : "FAILED";
}

static bool command(const mf_io_t *io, uint8_t c) {
  return io->write(io->ctx, &c, 1, NULL, 0);
}

static bool status(const mf_io_t *io, uint8_t which, uint8_t *value) {
  return io->read(io->ctx, &which, 1, value, 1);
}

static bool idle(const mf_io_t *io, uint32_t limit_ms) {
  uint32_t from = io->ms(io->ctx);
  for(int polls = 0; polls < WAIT_POLLS; polls++) {
    uint8_t s;
    if(!status(io, CMD_STATUS, &s)) return false;
    if(!(s & STATUS_BUSY)) return true;
    if(io->ms(io->ctx) - from > limit_ms) return false;
    io->delay_us(io->ctx, 50);
  }
  return false;
}

static bool enable(const mf_io_t *io) {
  uint8_t s;
  return command(io, CMD_ENABLE) && status(io, CMD_STATUS, &s) &&
         (s & (STATUS_ENABLED | STATUS_BUSY)) == STATUS_ENABLED;
}

static void put_address(uint8_t *c, uint8_t code, uint32_t address) {
  c[0] = code;
  c[1] = (uint8_t)(address >> 16);
  c[2] = (uint8_t)(address >> 8);
  c[3] = (uint8_t)address;
}

// The only two functions that change the flash. Both refuse anything that is not
// wholly below MF_LIMIT.
static bool erase(const mf_io_t *io, uint32_t address, uint32_t size) {
  uint8_t c[4];
  if((size != SECTOR && size != BLOCK) || address % size ||
     address >= MF_LIMIT || size > MF_LIMIT - address) return false;
  put_address(c, size == BLOCK ? CMD_BLOCK : CMD_SECTOR, address);
  return enable(io) && io->write(io->ctx, c, 4, NULL, 0) &&
         idle(io, size == BLOCK ? WAIT_BLOCK_MS : WAIT_SECTOR_MS);
}

static bool program(const mf_io_t *io, uint32_t address, const uint8_t *data,
                    uint32_t size) {
  uint8_t c[4];
  if(!size || size > PAGE || address % PAGE + size > PAGE ||
     address >= MF_LIMIT || size > MF_LIMIT - address) return false;
  put_address(c, CMD_PROGRAM, address);
  return enable(io) && io->write(io->ctx, c, 4, data, (int)size) &&
         idle(io, WAIT_PAGE_MS);
}

static uint8_t buffer[SECTOR];

static bool read_at(const mf_io_t *io, uint32_t address, uint8_t *into, uint32_t size) {
  uint8_t c[4];
  put_address(c, CMD_READ, address);
  return io->read(io->ctx, c, 4, into, (int)size);
}

static void report(const mf_io_t *io, int percent) {
  if(io->progress) io->progress(io->ctx, percent);
}

// the checksum of what the flash holds from "from" up to "to"
static bool read_sum(const mf_io_t *io, uint32_t from, uint32_t to, uint32_t *sum,
                     int percent, int span) {
  uint32_t crc = 0;
  for(uint32_t at = from; at < to; ) {
    uint32_t n = to - at < SECTOR ? to - at : SECTOR;
    if(!read_at(io, at, buffer, n)) return false;
    crc = cs_crc32(crc, buffer, n);
    at += n;
    report(io, percent + (int)((uint64_t)(at - from) * span / (to - from)));
  }
  *sum = crc;
  return true;
}

static mf_result_t one_pass(const mf_io_t *io, const uint8_t *image,
                            uint32_t head_crc) {
  uint32_t sum;
  // the first sector first: from here on the old image cannot start
  report(io, 1);
  bool done = erase(io, 0, SECTOR);
  if(!read_at(io, 0, buffer, PAGE)) return MF_ERASE_FAILED;
  bool blank = true;
  for(uint32_t i = 0; i < PAGE; i++) blank = blank && buffer[i] == 0xff;
  if(!done || !blank) {
    // said to be unchanged only if it reads as it did
    if(!blank && read_sum(io, 0, MF_HEAD, &sum, 1, 0) && sum == head_crc)
      return MF_NOT_ERASED;
    return MF_ERASE_FAILED;
  }

  for(uint32_t at = 0; at < MF_BYTES; at += BLOCK) {
    if(!erase(io, at, BLOCK)) return MF_ERASE_FAILED;
    report(io, 2 + (int)((uint64_t)at * 13 / MF_BYTES));
  }
  // all but the first page
  for(uint32_t at = PAGE; at < MF_BYTES; at += PAGE) {
    uint32_t n = MF_BYTES - at < PAGE ? MF_BYTES - at : PAGE;
    if(!program(io, at, image + at, n)) return MF_PROGRAM_FAILED;
    if(!(at % SECTOR)) report(io, 15 + (int)((uint64_t)at * 50 / MF_BYTES));
  }
  if(!read_sum(io, PAGE, MF_BYTES, &sum, 65, 32) ||
     sum != cs_crc32(0, image + PAGE, MF_BYTES - PAGE))
    return MF_VERIFY_FAILED;
  // the first page without the sync word
  static uint8_t first[PAGE];
  memcpy(first, image, PAGE);
  first[MF_SYNC_AT] = first[MF_SYNC_AT + 1] = 0xff;
  if(!program(io, 0, first, PAGE)) return MF_PROGRAM_FAILED;
  if(!read_sum(io, 0, PAGE, &sum, 97, 1) || sum != cs_crc32(0, first, PAGE))
    return MF_VERIFY_FAILED;
  // and the sync word: now it is an image
  if(!program(io, MF_SYNC_AT, image + MF_SYNC_AT, 2) ||
     !read_sum(io, 0, PAGE, &sum, 98, 2) || sum != cs_crc32(0, image, PAGE)) {
    erase(io, 0, SECTOR);       // whatever is there must not pass for one
    return MF_VERIFY_FAILED;
  }
  report(io, 100);
  return MF_OK;
}

mf_result_t mf_write(const mf_io_t *io, const uint8_t *image, uint32_t size,
                     uint32_t crc, uint32_t head_crc) {
  if(!mf_image_ok(image, size) || cs_crc32(0, image, size) != crc) return MF_BAD_IMAGE;

  // A core may have left the chip reading continuously (sixteen clocks with the
  // data line high end that) or asleep (AB ends that).
  static const uint8_t ones[2] = { 0xff, 0xff };
  if(!io->write(io->ctx, ones, 2, NULL, 0) || !command(io, CMD_WAKE))
    return MF_NO_LINK;
  io->delay_us(io->ctx, 100);
  if(!idle(io, WAIT_START_MS)) return MF_BUSY;

  uint8_t id[3] = {0}, c = CMD_ID, s = 0, s2 = 0;
  for(int tries = 0; ; tries++) {
    if(!io->read(io->ctx, &c, 1, id, 3)) return MF_NO_LINK;
    if(!memcmp(id, chip_id, 3)) break;
    if(tries) return MF_WRONG_CHIP;
  }
  if(!status(io, CMD_STATUS, &s) || !status(io, CMD_STATUS2, &s2)) return MF_NO_LINK;
  if((s & STATUS_PROTECT) || (s2 & STATUS2_COMPLEMENT)) return MF_PROTECTED;

  uint32_t head;
  if(!read_sum(io, 0, MF_HEAD, &head, 0, 0)) return MF_NO_LINK;
  if(head != head_crc) return MF_READ_MISMATCH;

  mf_result_t result = one_pass(io, image, head_crc);
  if(result == MF_OK || result == MF_NOT_ERASED) return result;
  // once more: whatever made it fail may have passed
  if(!idle(io, WAIT_BLOCK_MS)) return result;
  mf_result_t again = one_pass(io, image, head_crc);
  // a second pass that could not even erase leaves the first one's damage
  return again == MF_NOT_ERASED ? result : again;
}
