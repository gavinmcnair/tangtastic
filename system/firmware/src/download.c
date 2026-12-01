/*
  download.c - see download.h
*/

#include <stdio.h>

#include "download.h"

dl_end_t dl_copy(const dl_io_t *io, void *ctx, uint32_t size, uint8_t *buffer, int cap,
                 dl_record_t *r) {
  r->bytes = r->reads = 0;
  r->net_us = r->write_us = r->screen_us = 0;
  r->end = DL_OK;

  while(r->bytes < size && r->end == DL_OK) {
    int want = size - r->bytes < (uint32_t)cap ? (int)(size - r->bytes) : cap;
    int have = 0;
    uint64_t t0 = io->now_us();
    while(have < want) {
      int n = io->read(ctx, buffer + have, want - have);
      if(n <= 0) {
        r->end = DL_READ_FAILED;        // what did arrive is still written
        break;
      }
      have += n;
      r->reads++;
    }
    uint64_t t1 = io->now_us();
    r->net_us += t1 - t0;
    if(!have) break;

    bool written = io->write(ctx, buffer, have);
    uint64_t t2 = io->now_us();
    r->write_us += t2 - t1;
    if(!written) {
      r->end = DL_WRITE_FAILED;
      break;
    }
    r->bytes += (uint32_t)have;
    if(io->progress) {
      io->progress(r->bytes, size);
      r->screen_us += io->now_us() - t2;
    }
  }
  return r->end;
}

// written by whoever downloads, read by the network server: at worst one line
// asked for during a download's last moment is muddled
static dl_record_t kept[DL_KEPT];
static unsigned count;

void dl_keep(const dl_record_t *r) {
  kept[count % DL_KEPT] = *r;
  count++;
}

static unsigned long ms(uint64_t us) { return (unsigned long)((us + 500) / 1000); }

bool dl_line(int index, char *line, size_t cap) {
  static const char *const ends[] =
    { "ok", "NOT OPENED", "NO FILE", "READ FAILED", "WRITE FAILED", "BAD DATA" };
  if(index < 0 || index >= DL_KEPT || (unsigned)index >= count) return false;
  const dl_record_t *r = &kept[(count - 1 - (unsigned)index) % DL_KEPT];
  // tenths of a KB (1000 bytes) a second
  unsigned long rate = r->total_us ?
    (unsigned long)((uint64_t)r->bytes * 10000 / r->total_us) : 0;
  int used = snprintf(line, cap,
           "#%u %s %lu/%lu B %s %lu.%lu KB/s total %lu ms: connect %lu, file %lu, "
           "network %lu, card %lu, screen %lu; reads %lu, card retries %lu, wifi %s",
           count - (unsigned)index, r->name, (unsigned long)r->bytes,
           (unsigned long)r->size, ends[r->end], rate / 10, rate % 10, ms(r->total_us),
           ms(r->connect_us), ms(r->prepare_us), ms(r->net_us), ms(r->write_us),
           ms(r->screen_us), (unsigned long)r->reads, (unsigned long)r->card_retries,
           r->wifi_awake ? "awake" : "saving");
  if(used < 0 || (size_t)used >= cap) return true;
  if(r->writer_us)
    used += snprintf(line + used, cap - used, "; writing task %lu ms", ms(r->writer_us));
  if((size_t)used >= cap) return true;
  if(r->packed)
    used += snprintf(line + used, cap - used, "; gzip %lu B, unpack %lu ms",
                     (unsigned long)r->packed, ms(r->unpack_us));
  else if(r->plain_why)
    used += snprintf(line + used, cap - used, "; plain: %s", r->plain_why);
  if((size_t)used < cap && r->free_least)
    used += snprintf(line + used, cap - used, "; head %lu ms, free %lu B",
                     ms(r->head_us), (unsigned long)r->free_least);
  if((size_t)used < cap && r->why[0])
    snprintf(line + used, cap - used, "; why: %.*s", (int)sizeof(r->why), r->why);
  return true;
}
