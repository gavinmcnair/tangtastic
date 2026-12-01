// Keeps the card's music folder as the server's (cores/_music/): one piece of
// work a call, the listing or one file, through the same change check and
// download as the cores (card_copy.h). Only .qoa files. Files only on the card
// are left alone. Plain C.
#ifndef MUSIC_SYNC_H
#define MUSIC_SYNC_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "card_copy.h"

#define MUSIC_FOLDER   "/sd/music"
#define MUSIC_RECORDS  "/sd/music/.server"
#define MUSIC_NAME     100              // longest file name taken, with its 0
#define MUSIC_LIST     (12 * 1024)      // most bytes of names held
#define MUSIC_TRACK_MOST (64u * 1024 * 1024)

typedef struct {
  void *ctx;
  const cc_env_t *card;
  // every file name in the server's music folder; false if not all came
  bool (*names)(void *ctx, void (*name)(void *to, const char *name), void *to);
  // the address of a file there; false if it does not fit
  bool (*url)(void *ctx, char *to, size_t size, const char *name);
  void (*mkdir)(void *ctx, const char *path);
  // true: the last download was given up so that the menu could be answered
  bool (*cut_short)(void *ctx);
  void *(*alloc)(size_t bytes);
  void (*release)(void *memory);
} ms_env_t;

typedef struct {                        // all zero: a fresh start
  char *list;                           // names, each ending in 0
  uint32_t bytes, at;
  bool listed, done;
  uint8_t tries;                        // of the file at "at"
  uint16_t fetched, failed, files;
} ms_t;

// Does one piece of work. Returns how long to wait before the next call in ms,
// or 0: the folder is up to date (as far as it can be) for this run.
uint32_t music_sync_step(ms_t *s, const ms_env_t *env);

// gives back what is held; the next step starts again from the listing (nothing
// is fetched that the card already has)
void music_sync_forget(ms_t *s, const ms_env_t *env);

// a name the music folder takes: .qoa, safe on the card
bool music_sync_name_ok(const char *name);
#endif
