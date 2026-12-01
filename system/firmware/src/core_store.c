// see core_store.h
#include <stddef.h>
#include <string.h>
#include "core_store.h"

#define CS_MAGIC 0x45524f43u    // "CORE"

typedef struct {
  uint32_t magic;
  uint32_t size;
  uint32_t crc;                 // of the core
  char key[CS_KEY];
  uint32_t check;               // CRC of the fields above
} cs_header_t;

_Static_assert(sizeof(cs_header_t) <= CS_PAGE, "the header is one page");

uint32_t cs_crc32(uint32_t crc, const uint8_t *data, uint32_t length) {
  // four bits at a time: quick enough for a megabyte, and a small table
  static const uint32_t table[16] = {
    0x00000000, 0x1db71064, 0x3b6e20c8, 0x26d930ac,
    0x76dc4190, 0x6b6b51f4, 0x4db26158, 0x5005713c,
    0xedb88320, 0xf00f9344, 0xd6d6a3e8, 0xcb61b38c,
    0x9b64c2b0, 0x86d3d2d4, 0xa00ae278, 0xbdbdf21c };
  crc = ~crc;
  while(length--) {
    crc ^= *data++;
    crc = (crc >> 4) ^ table[crc & 15];
    crc = (crc >> 4) ^ table[crc & 15];
  }
  return ~crc;
}

bool cs_holds(const cs_io_t *io, const char *key, uint32_t size) {
  cs_header_t h;
  memcpy(&h, io->flash(io->ctx, CS_HEADER_OFFSET), sizeof(h));
  if(h.magic != CS_MAGIC || h.size != size || !size || size > CS_MAX_CORE) return false;
  if(h.check != cs_crc32(0, (const uint8_t *)&h, offsetof(cs_header_t, check))) return false;
  if(strlen(key) >= CS_KEY || strncmp(h.key, key, CS_KEY)) return false;
  return cs_crc32(0, cs_data(io), size) == h.crc;
}

bool cs_peek(const cs_io_t *io, char *key, uint32_t *size) {
  cs_header_t h;
  memcpy(&h, io->flash(io->ctx, CS_HEADER_OFFSET), sizeof(h));
  h.key[CS_KEY - 1] = 0;
  if(h.magic != CS_MAGIC || !cs_holds(io, h.key, h.size)) return false;
  memcpy(key, h.key, CS_KEY);
  *size = h.size;
  return true;
}

bool cs_stage(const cs_io_t *io, const char *key, uint32_t size) {
  static uint8_t sector[CS_SECTOR];     // only the launcher stages
  if(!size || size > CS_MAX_CORE || strlen(key) >= CS_KEY) return false;

  // from here until the end the slot holds nothing
  if(!io->erase(io->ctx, CS_HEADER_OFFSET, CS_SECTOR)) return false;

  uint32_t crc = 0;
  for(uint32_t done = 0; done < size; ) {
    uint32_t n = size - done < CS_SECTOR ? size - done : CS_SECTOR;
    for(uint32_t have = 0; have < n; ) {
      int got = io->read(io->ctx, sector + have, (int)(n - have));
      if(got <= 0 || (uint32_t)got > n - have) return false;
      have += (uint32_t)got;
    }
    crc = cs_crc32(crc, sector, n);
    memset(sector + n, 0xff, CS_SECTOR - n);

    if(done % CS_BLOCK == 0) {          // erase the block this begins
      uint32_t left = (size - done + CS_SECTOR - 1) / CS_SECTOR * CS_SECTOR;
      if(!io->erase(io->ctx, CS_SLOT_OFFSET + done, left < CS_BLOCK ? left : CS_BLOCK))
        return false;
    }
    if(!io->program(io->ctx, CS_SLOT_OFFSET + done, sector, CS_SECTOR)) return false;
    done += n;
  }
  if(cs_crc32(0, cs_data(io), size) != crc) return false;

  memset(sector, 0xff, CS_PAGE);
  cs_header_t h;
  memset(&h, 0, sizeof(h));
  h.magic = CS_MAGIC;
  h.size = size;
  h.crc = crc;
  strcpy(h.key, key);
  h.check = cs_crc32(0, (const uint8_t *)&h, offsetof(cs_header_t, check));
  memcpy(sector, &h, sizeof(h));
  if(!io->program(io->ctx, CS_HEADER_OFFSET, sector, CS_PAGE)) return false;
  return cs_holds(io, key, size);
}
