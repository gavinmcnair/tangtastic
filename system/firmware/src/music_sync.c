// See music_sync.h.
#include "music_sync.h"

#include <stdio.h>
#include <string.h>
#include <strings.h>

#define RETRY   60000u          // the server did not answer
#define SOON     5000u          // given up for the menu
#define NEXT      300u          // the pause after a file looked at, or a small one
#define FETCHED  1000u          // after a track fetched: a longer one

bool music_sync_name_ok(const char *name) {
  size_t n = strlen(name);
  if(n < 5 || n >= MUSIC_NAME || name[0] == '.') return false;
  for(size_t i = 0; i < n; i++) {
    unsigned char c = (unsigned char)name[i];
    if(c < 32 || c > 126 || strchr("\"*/:<>?\\|", c)) return false;
  }
  return !strcasecmp(name + n - 4, ".qoa");
}

typedef struct { char *at; uint32_t bytes; bool full; } names_t;

static void take_name(void *to, const char *name) {
  names_t *n = to;
  if(!music_sync_name_ok(name)) return;
  size_t length = strlen(name) + 1;
  if(n->bytes + length > MUSIC_LIST) { n->full = true; return; }
  memcpy(n->at + n->bytes, name, length);
  n->bytes += (uint32_t)length;
}

static uint32_t finish(ms_t *s, const ms_env_t *e) {
  if(s->list) e->release(s->list);
  s->list = NULL;
  s->done = true;
  return 0;
}

void music_sync_forget(ms_t *s, const ms_env_t *e) {
  if(s->done) return;
  if(s->list) e->release(s->list);
  memset(s, 0, sizeof(*s));
}

static uint32_t get_list(ms_t *s, const ms_env_t *e) {
  names_t n = { e->alloc(MUSIC_LIST), 0, false };
  if(!n.at) return RETRY;
  if(!e->names(e->ctx, take_name, &n)) {
    e->release(n.at);
    return RETRY;
  }
  s->listed = true;
  if(!n.bytes) {
    e->release(n.at);
    return finish(s, e);
  }
  // only what is needed is kept while the files are looked at
  s->list = e->alloc(n.bytes);
  if(s->list) {
    memcpy(s->list, n.at, n.bytes);
    e->release(n.at);
  } else s->list = n.at;
  s->bytes = n.bytes;
  s->at = 0;
  s->tries = 0;
  e->mkdir(e->ctx, MUSIC_FOLDER);
  e->mkdir(e->ctx, MUSIC_RECORDS);
  return NEXT;
}

uint32_t music_sync_step(ms_t *s, const ms_env_t *e) {
  if(s->done) return 0;
  if(!s->listed) return get_list(s, e);
  if(s->at >= s->bytes) return finish(s, e);

  const char *name = s->list + s->at;
  size_t length = strlen(name);
  static char url[420], path[MUSIC_NAME + 32], record[MUSIC_NAME + 40];
  cc_result_t r;
  memset(&r, 0, sizeof(r));
  if(e->url(e->ctx, url, sizeof(url), name)) {
    snprintf(path, sizeof(path), MUSIC_FOLDER "/%s", name);
    snprintf(record, sizeof(record), MUSIC_RECORDS "/%s.ver", name);
    card_copy_refresh(e->card, url, path, record, MUSIC_TRACK_MOST, true, &r);
    if(r.failed && e->cut_short(e->ctx)) return SOON;
    if(!r.server) {
      // a name that cannot be had is passed over after a few goes
      if(++s->tries < 3) return RETRY;
      s->failed++;
    } else if(r.failed) {
      if(++s->tries < 3) return SOON;
      s->failed++;
    } else if(r.fetched) s->fetched++;
  } else s->failed++;
  s->files++;
  s->tries = 0;
  s->at += (uint32_t)length + 1;
  return s->at >= s->bytes ? finish(s, e) : r.fetched ? FETCHED : NEXT;
}
