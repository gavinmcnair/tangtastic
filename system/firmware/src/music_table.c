// See music_table.h.
#include "music_table.h"
#include "ff.h"

#include <stdio.h>
#include <string.h>
#include <strings.h>

#define CMD_STATUS 0x20
#define CMD_TABLE  0x21
#define CMD_COMMIT 0x22
#define CMD_HOLD   0x23

// too big for a task's stack; one caller at a time
static DIR dir;
static FILINFO info;
static FIL file;
static uint8_t entry[MT_ENTRY];
static char path[sizeof(MT_FOLDER) + 1 + MT_NAME + 4];

static uint32_t hash(const void *from, int bytes) {
  const uint8_t *p = from;
  uint32_t h = 2166136261u;             // FNV-1a
  while(bytes--) h = (h ^ *p++) * 16777619u;
  return h;
}

bool mt_status(const mt_env_t *e, mt_status_t *s) {
  uint8_t b[8];
  e->begin(e->ctx);
  e->xfer(e->ctx, CMD_STATUS);
  for(int i = 0; i < 8; i++) b[i] = e->xfer(e->ctx, 0);
  e->end(e->ctx);
  if(b[0] != 0xa5 || b[1] != 'Q') return false;
  s->flags = b[2];
  s->count = (uint16_t)(b[3] << 8 | b[4]);
  s->generation = b[5];
  s->state = b[6];
  s->track = b[7];
  return true;
}

// the core stops, and gives the card up; false if it does not say so in time
static bool hold(mt_t *t, const mt_env_t *e) {
  e->begin(e->ctx);
  e->xfer(e->ctx, CMD_HOLD);
  e->end(e->ctx);
  t->holds++;
  mt_status_t s;
  for(int waited = 0; waited < MT_HOLD_MS; waited++) {
    if(!mt_status(e, &s)) return false;
    if(s.flags & MT_HELD_IDLE) return true;
    e->delay_ms(e->ctx, 1);
  }
  t->no_answer++;
  return false;
}

static void send_entry(const mt_env_t *e, int index) {
  unsigned word = (unsigned)index * (MT_ENTRY / 4);
  e->begin(e->ctx);
  e->xfer(e->ctx, CMD_TABLE);
  e->xfer(e->ctx, (uint8_t)(word >> 8));
  e->xfer(e->ctx, (uint8_t)word);
  for(int i = 0; i < MT_ENTRY; i++) e->xfer(e->ctx, entry[i]);
  e->end(e->ctx);
}

static void commit(mt_t *t, const mt_env_t *e) {
  e->begin(e->ctx);
  e->xfer(e->ctx, CMD_COMMIT);
  e->xfer(e->ctx, (uint8_t)(t->count >> 8));
  e->xfer(e->ctx, (uint8_t)t->count);
  e->end(e->ctx);
  mt_status_t s;
  if(mt_status(e, &s)) t->generation = s.generation;
}

static void put32(uint8_t *to, uint32_t v) {
  to[0] = (uint8_t)v;
  to[1] = (uint8_t)(v >> 8);
  to[2] = (uint8_t)(v >> 16);
  to[3] = (uint8_t)(v >> 24);
}

// The file at "path" into "entry": its size and where it lies. The card's lock
// is held. False if it is not a QOA file or lies in too many pieces.
static bool describe(const char *name, int length) {
  static DWORD map[2 * MT_EXTENTS + 2];
  uint8_t magic[4];
  UINT got = 0;
  if(f_open(&file, path, FA_OPEN_EXISTING | FA_READ) != FR_OK) return false;
  FSIZE_t size = f_size(&file);
  bool good = size >= 16 && size < 0x80000000u &&
              f_read(&file, magic, 4, &got) == FR_OK && got == 4 &&
              !memcmp(magic, "qoaf", 4);
  if(good) {
    map[0] = sizeof(map) / sizeof(map[0]);
    file.cltbl = map;
    good = f_lseek(&file, CREATE_LINKMAP) == FR_OK;
  }
  if(good) {
    memset(entry, 0, sizeof(entry));
    memcpy(entry, name, (size_t)length);
    put32(entry + 96, (uint32_t)size);
    const FATFS *fs = file.obj.fs;
    uint32_t pieces = 0, sectors = 0;
    // the map: pairs of (clusters, first cluster), ending in a zero
    for(const DWORD *p = map + 1; good && *p; p += 2) {
      uint32_t count = p[0] * fs->csize;
      uint32_t first = (uint32_t)fs->database + (p[1] - 2) * fs->csize;
      if(pieces >= MT_EXTENTS) good = false;
      else {
        put32(entry + 104 + 8 * pieces, first);
        put32(entry + 108 + 8 * pieces, count);
        pieces++;
        sectors += count;
      }
    }
    put32(entry + 100, pieces);
    if(!pieces || sectors < (size + 511) / 512) good = false;
  }
  file.cltbl = NULL;
  f_close(&file);
  return good;
}

// of a track's name: the card does not tell capitals apart
static uint32_t name_hash(const void *from, int bytes) {
  char low[MT_NAME];
  for(int i = 0; i < bytes && i < MT_NAME; i++) {
    char c = ((const char *)from)[i];
    low[i] = (char)(c >= 'A' && c <= 'Z' ? c + 32 : c);
  }
  return hash(low, bytes);
}

static bool being_written(const mt_t *t, const char *file) {
  for(int i = 0; i < MT_WRITERS; i++)
    if(!strcasecmp(file, t->writing[i])) return true;
  return false;
}

static int find(const mt_t *t, uint32_t name) {
  for(int i = 0; i < t->count; i++)
    if(t->name[i] == name) return i;
  return -1;
}

// The next track of the folder into "entry". 1: there is one (*name: its hash),
// 0: no more.
static int next_track(mt_t *t, const mt_env_t *e, uint32_t *name) {
  for(;;) {
    e->lock(e->ctx);
    bool more = f_readdir(&dir, &info) == FR_OK && info.fname[0];
    bool good = false;
    int length = 0;
    if(more && !(info.fattrib & (AM_DIR | AM_HID)) && info.fname[0] != '.') {
      int n = (int)strlen(info.fname);
      length = n - 4;
      if(length > 0 && !strcasecmp(info.fname + length, ".qoa") &&
         !being_written(t, info.fname)) {
        if(length < MT_NAME) {
          snprintf(path, sizeof(path), MT_FOLDER "/%s", info.fname);
          good = describe(info.fname, length);
        }
        if(!good) t->left_out++;
      }
    }
    e->unlock(e->ctx);
    if(!more) return 0;
    if(good) {
      *name = name_hash(entry, length);
      return 1;
    }
  }
}

static bool open_folder(const mt_env_t *e) {
  e->lock(e->ctx);
  bool open = f_opendir(&dir, MT_FOLDER) == FR_OK;
  e->unlock(e->ctx);
  return open;
}

static void close_folder(const mt_env_t *e) {
  e->lock(e->ctx);
  f_closedir(&dir);
  e->unlock(e->ctx);
}

// the whole table afresh; the core lets go first if it has one
static void rebuild(mt_t *t, const mt_env_t *e) {
  mt_status_t s;
  if(!mt_status(e, &s)) return;
  if((s.flags & MT_IN_USE) && !hold(t, e)) {
    t->sent = false;            // try again at the next step
    return;
  }
  t->count = 0;
  t->left_out = 0;
  t->changed = false;
  if(open_folder(e)) {
    uint32_t name;
    while(next_track(t, e, &name)) {
      if(t->count >= MT_MOST || find(t, name) >= 0) { t->left_out++; continue; }
      send_entry(e, t->count);
      t->name[t->count] = name;
      t->sum[t->count] = hash(entry, MT_ENTRY);
      t->count++;
    }
    close_folder(e);
  }
  commit(t, e);                 // none: nothing in use, and no longer held
  t->sends++;
  t->sent = true;
}

// new files are added at the end while the music goes on; anything else that
// differs means a rebuild
static void update(mt_t *t, const mt_env_t *e) {
  static uint8_t seen[MT_MOST / 8];
  memset(seen, 0, sizeof(seen));
  t->changed = false;
  t->left_out = 0;
  uint16_t had = t->count;
  bool differs = false;
  if(open_folder(e)) {
    uint32_t name;
    while(!differs && next_track(t, e, &name)) {
      int i = find(t, name);
      uint32_t sum = hash(entry, MT_ENTRY);
      if(i >= 0 && i < had) {
        if(t->sum[i] != sum) differs = true;
        seen[i / 8] |= (uint8_t)(1 << (i % 8));
      } else if(i < 0 && t->count < MT_MOST) {
        send_entry(e, t->count);
        t->name[t->count] = name;
        t->sum[t->count] = sum;
        t->count++;
      } else t->left_out++;
    }
    close_folder(e);
  }
  for(int i = 0; i < had; i++)
    if(!(seen[i / 8] & (1 << (i % 8)))) differs = true;
  if(differs) rebuild(t, e);
  else if(t->count != had) {
    commit(t, e);
    t->appends++;
  }
}

void mt_step(mt_t *t, const mt_env_t *e) {
  mt_status_t s;
  if(!mt_status(e, &s)) {
    t->sent = false;
    return;
  }
  if(!(s.flags & MT_MEMORY_READY)) return;
  bool in_use = (s.flags & MT_IN_USE) != 0;
  // a core loaded again has lost it
  if(t->count ? !in_use || s.count != t->count || s.generation != t->generation
              : in_use)
    t->sent = false;
  if(!t->sent) rebuild(t, e);
  else if(t->changed) update(t, e);
}

void mt_gone(mt_t *t) { t->sent = false; }

void mt_writing(mt_t *t, const mt_env_t *e, const char *name, bool menu) {
  int slot = 0;
  while(slot < MT_WRITERS - 1 && t->writing[slot][0] &&
        strcasecmp(name, t->writing[slot])) slot++;
  snprintf(t->writing[slot], sizeof(t->writing[slot]), "%s", name);
  t->changed = true;
  if(!menu || !t->sent) {
    t->sent = false;
    return;
  }
  int length = (int)strlen(name) - 4;
  if(length > 0 && length < MT_NAME && find(t, name_hash(name, length)) >= 0)
    rebuild(t, e);              // without it
}

void mt_written(mt_t *t, const char *name) {
  for(int i = 0; i < MT_WRITERS; i++)
    if(!strcasecmp(name, t->writing[i])) {
      t->writing[i][0] = 0;
      break;
    }
  t->changed = true;
}

void mt_report(const mt_t *t, char *line, int bytes) {
  snprintf(line, (size_t)bytes, "music table: %u tracks, %s, sent %u times, added to %u "
           "times, held %u (%u without an answer), %u files left out\n", t->count,
           t->sent ? "with the menu" : "not with the menu", t->sends, t->appends,
           t->holds, t->no_answer, t->left_out);
}
