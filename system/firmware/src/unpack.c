/*
  unpack.c - see unpack.h
*/

#include <string.h>

#include "zlib.h"

#include "unpack.h"

#define WINDOW (1u << UNPACK_WINDOW_BITS)

struct unpack {
  z_stream z;
  void *(*alloc)(size_t);
  void (*release)(void *);
  uint8_t *window, *in, *out;
};

static voidpf z_alloc(voidpf opaque, uInt items, uInt size) {
  unpack_t *u = opaque;
  size_t n = (size_t)items * size;
  // zlib asks for its window only at the first output: it is taken before that,
  // so that no download starts and then finds there is no room
  return n == WINDOW ? u->window : u->alloc(n);
}

static void z_release(voidpf opaque, voidpf p) {
  unpack_t *u = opaque;
  if(p != u->window) u->release(p);
}

unpack_t *unpack_new(void *(*alloc)(size_t), void (*release)(void *)) {
  unpack_t *u = alloc(sizeof(unpack_t));
  if(!u) return NULL;
  memset(u, 0, sizeof(*u));
  u->alloc = alloc;
  u->release = release;
  u->z.zalloc = z_alloc;
  u->z.zfree = z_release;
  u->z.opaque = u;
  u->window = alloc(WINDOW);
  u->in = alloc(UNPACK_IN);
  u->out = alloc(UNPACK_OUT);
  // 16: gzip wrapping only
  if(!u->window || !u->in || !u->out ||
     inflateInit2(&u->z, 16 + UNPACK_WINDOW_BITS) != Z_OK) {
    unpack_free(u);
    return NULL;
  }
  return u;
}

void unpack_free(unpack_t *u) {
  if(!u) return;
  if(u->z.state) inflateEnd(&u->z);
  if(u->window) u->release(u->window);
  if(u->in) u->release(u->in);
  if(u->out) u->release(u->out);
  u->release(u);
}

dl_end_t unpack_copy(unpack_t *u, const dl_io_t *io, void *ctx, uint32_t packed,
                     uint32_t size, dl_record_t *r) {
  z_stream *z = &u->z;
  uint32_t got = 0;             // packed bytes taken from the network
  uint32_t have = 0;            // unpacked bytes waiting in u->out
  int status = Z_OK;

  r->bytes = r->reads = r->packed = 0;
  r->net_us = r->unpack_us = r->write_us = r->screen_us = 0;
  r->end = DL_OK;
  if(inflateReset(z) != Z_OK) return r->end = DL_BAD_DATA;
  z->avail_in = 0;

  while(status != Z_STREAM_END) {
    if(!z->avail_in && got < packed) {
      int want = packed - got < UNPACK_IN ? (int)(packed - got) : UNPACK_IN;
      uint64_t t0 = io->now_us();
      int n = io->read(ctx, u->in, want);
      r->net_us += io->now_us() - t0;
      if(n <= 0) return r->end = DL_READ_FAILED;
      got += (uint32_t)n;
      r->packed = got;
      r->reads++;
      z->next_in = u->in;
      z->avail_in = (uInt)n;
    }
    z->next_out = u->out + have;
    z->avail_out = UNPACK_OUT - have;
    uint64_t t1 = io->now_us();
    status = inflate(z, Z_NO_FLUSH);
    r->unpack_us += io->now_us() - t1;
    // Z_BUF_ERROR: nothing it could do. Right only when it wants more input and
    // there is more: otherwise the stream goes on past its end
    if(status != Z_OK && status != Z_STREAM_END &&
       !(status == Z_BUF_ERROR && !z->avail_in && got < packed))
      return r->end = DL_BAD_DATA;
    have = UNPACK_OUT - z->avail_out;
    if(have > size - r->bytes) return r->end = DL_BAD_DATA;   // longer than it may be
    if(have != UNPACK_OUT && status != Z_STREAM_END) continue;

    // whole sectors, one write each: the card is shared, and each write holds
    // its lock only as long as an ordinary download's
    for(uint32_t at = 0; at < have; ) {
      int n = have - at < UNPACK_SECTOR ? (int)(have - at) : UNPACK_SECTOR;
      uint64_t t2 = io->now_us();
      bool written = io->write(ctx, u->out + at, n);
      uint64_t t3 = io->now_us();
      r->write_us += t3 - t2;
      if(!written) return r->end = DL_WRITE_FAILED;
      at += (uint32_t)n;
      r->bytes += (uint32_t)n;
      if(io->progress) {
        io->progress(r->bytes, size);
        r->screen_us += io->now_us() - t3;
      }
    }
    have = 0;
  }
  // zlib has checked the stream's own length and check value
  if(r->bytes != size || got != packed || z->avail_in) r->end = DL_BAD_DATA;
  return r->end;
}

unpack_how_t unpack_try(const char *url, const unpack_env_t *env, const dl_io_t *io,
                        void *ctx, dl_record_t *r) {
  char date[UNPACK_DATE] = "", sent_date[UNPACK_DATE] = "";
  uint32_t size = 0, length = 0;
  bool gzip = false;

  r->packed = 0;
  r->plain_why = NULL;

  uint64_t t0 = io->now_us();
  bool answered = env->head(ctx, url, &size, date);
  r->head_us = (uint32_t)(io->now_us() - t0);
  if(!answered) {
    r->plain_why = "no answer";
    // after a long wait a second request would only double it
    if(r->head_us < UNPACK_GIVE_UP_US) return UNPACK_PLAIN;
    r->end = DL_NO_FILE;
    return UNPACK_FAILED;
  }
  if(size < UNPACK_FROM) { r->plain_why = "small"; return UNPACK_PLAIN; }

  // the memory first: gzip is not accepted unless it could be unpacked
  unpack_t *u = env->free_memory(ctx) >= UNPACK_NEEDS + UNPACK_SPARE
                  ? unpack_new(env->alloc, env->release) : NULL;
  if(!u) { r->plain_why = "memory"; return UNPACK_PLAIN; }

  uint64_t t1 = io->now_us();
  unpack_how_t how = UNPACK_PLAIN;
  if(!env->open(ctx, url, &length, sent_date, &gzip)) {
    r->plain_why = "gzip request failed";
  } else {
    r->connect_us = io->now_us() - t1;
    // a compressed copy of what the file was before it changed is worse than none
    if(gzip && (!date[0] || strcmp(date, sent_date))) {
      r->plain_why = "gzip out of date";
    } else if(gzip && (!length || length >= size)) {
      r->plain_why = "gzip no smaller";
    } else if(!gzip && length != size) {
      r->plain_why = "file changed";
    } else {
      r->size = size;
      uint64_t t2 = io->now_us();
      bool started = env->start(ctx, size);
      r->prepare_us = io->now_us() - t2;
      if(!started) {
        r->end = DL_NO_FILE;
        how = UNPACK_FAILED;
      } else {
        // sent plain after all: it is the file, and already on its way
        dl_end_t end = gzip ? unpack_copy(u, io, ctx, length, size, r)
                            : dl_copy(io, ctx, size, u->out, UNPACK_SECTOR, r);
        if(!gzip) r->plain_why = "not offered";
        // the file may only now turn out not to be all there
        if(!env->finish(ctx, end == DL_OK) && end == DL_OK) end = r->end = DL_WRITE_FAILED;
        if(end == DL_OK) how = UNPACK_DONE;
        else if(end == DL_BAD_DATA) r->plain_why = "bad gzip";
        else how = UNPACK_FAILED;       // the network or the card
      }
    }
    env->close(ctx);
  }
  unpack_free(u);
  return how;
}
