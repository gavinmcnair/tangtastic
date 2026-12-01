/*
  unpack.h - a gzip download unpacked into a file as it arrives

  Like download.h: no FreeRTOS, lwIP or FatFs here, so the Mac can test it
  (system/tests/download). zlib does the unpacking (pico/vendor/zlib); why gzip
  and not zstd: system/tests/compress_mini.
*/

#ifndef UNPACK_H
#define UNPACK_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "download.h"

// gzip's usual 32 KB window, so that whatever an ordinary web server sends as
// gzip can be unpacked: the request has no way to ask for less
#define UNPACK_WINDOW_BITS 15
#define UNPACK_IN     2048      // bytes asked of the network at once
#define UNPACK_OUT    4096      // unpacked bytes collected before they are written
#define UNPACK_SECTOR 512       // one write() never takes more
// the most the allocations of one download come to: zlib's state and window, and
// the two buffers. For asking "is there room" first
#define UNPACK_NEEDS  (48u * 1024u)

typedef struct unpack unpack_t;

// Takes all the memory one download needs, from "alloc", before anything is
// asked of the server. NULL when it cannot be had
unpack_t *unpack_new(void *(*alloc)(size_t), void (*release)(void *));
void unpack_free(unpack_t *u);

// Copies "packed" bytes of one gzip stream, from io->read, into exactly "size"
// bytes given to io->write in pieces of UNPACK_SECTOR (the last may be short).
// DL_OK only when the stream ends exactly at both ends and its check value is
// right. DL_BAD_DATA: damaged, short, long or not gzip at all - what was written
// is then worthless. Nothing beyond "size" bytes is ever written.
// Sets r's bytes, packed, reads, net_us, unpack_us, write_us, screen_us and end.
dl_end_t unpack_copy(unpack_t *u, const dl_io_t *io, void *ctx, uint32_t packed,
                     uint32_t size, dl_record_t *r);

/* ---- asking the server for the file compressed ------------------------------

  Ordinary HTTP: the request says "Accept-Encoding: gzip", and a reply marked
  "Content-Encoding: gzip" is unpacked into the file. */

#define UNPACK_FROM  (64u * 1024u)      // smaller files are fetched as they are
#define UNPACK_SPARE (12u * 1024u)      // task memory left for everyone else
#define UNPACK_DATE  40
#define UNPACK_GIVE_UP_US 3000000u      // an unanswered request this slow is the end

typedef struct {
  // the size and date the server gives for "url" itself, without its contents
  bool (*head)(void *ctx, const char *url, uint32_t *size, char date[UNPACK_DATE]);
  // asks for "url", gzip accepted: on true the body, "*length" bytes, is then
  // read with io->read, until close; "*gzip" says whether it came compressed
  bool (*open)(void *ctx, const char *url, uint32_t *length, char date[UNPACK_DATE],
               bool *gzip);
  void (*close)(void *ctx);
  // makes the file, empty or over what was there, ready for "size" bytes; after
  // a true, finish() is called once: it writes what is still waiting, closes the
  // file, and removes it when not "good" (it has its full size, so it would pass
  // for the real one). False: the file is not good after all, and was removed
  bool (*start)(void *ctx, uint32_t size);
  bool (*finish)(void *ctx, bool good);
  size_t (*free_memory)(void *ctx);
  void *(*alloc)(size_t);
  void (*release)(void *);
} unpack_env_t;

typedef enum {
  UNPACK_PLAIN,         // fetch the file the ordinary way; r->plain_why says why
  UNPACK_DONE,          // the file is on the card: unpacked, or as it came when
                        // the server sent it plain (r->packed 0, plain_why set)
  UNPACK_FAILED         // given up: r->end says what failed, as for the file itself
} unpack_how_t;

unpack_how_t unpack_try(const char *url, const unpack_env_t *env, const dl_io_t *io,
                        void *ctx, dl_record_t *r);

#endif
