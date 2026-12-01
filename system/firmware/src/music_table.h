// The menu core plays the music itself (loader/rtl/music_player.v). It cannot
// read the card's file system, so it is told once which tracks there are and
// where they lie: a table of names and card sectors, sent over SPI target 4.
// Plain C over FatFs; the link and the card's lock come in through mt_env_t.
// Not reentrant: the caller holds one lock around every call.
#ifndef MUSIC_TABLE_H
#define MUSIC_TABLE_H
#include <stdbool.h>
#include <stdint.h>

#define MT_FOLDER   "/sd/music"
#define MT_MOST     256         // tracks listed (the core would take 512)
#define MT_NAME     96          // a name in the table, with its 0
#define MT_EXTENTS  19          // pieces a file may lie in
#define MT_ENTRY    256         // bytes of an entry
#define MT_HOLD_MS  3000        // longest wait for the core to let the card go
#define MT_WRITERS  2           // files written at once: a download, an upload

// the core's status flags
#define MT_MEMORY_READY 0x01
#define MT_IN_USE       0x02
#define MT_HELD_IDLE    0x04
#define MT_PLAYING      0x08

typedef struct {
  uint8_t flags;
  uint16_t count;
  uint8_t generation, state, track;
} mt_status_t;

typedef struct {
  void *ctx;
  // one transfer to the core's sound target: select and send the target byte,
  // exchange a byte, deselect
  void (*begin)(void *ctx);
  uint8_t (*xfer)(void *ctx, uint8_t byte);
  void (*end)(void *ctx);
  void (*delay_ms)(void *ctx, int ms);
  // around every use of the file system
  void (*lock)(void *ctx);
  void (*unlock)(void *ctx);
} mt_env_t;

typedef struct {                // all zero: a fresh start
  bool sent;                    // the core has the table described here
  bool changed;                 // the folder is to be looked at again
  uint8_t generation;           // the core's, after our last commit
  uint16_t count;
  uint32_t name[MT_MOST];       // by index: the name's hash
  uint32_t sum[MT_MOST];        // and the entry's
  char writing[MT_WRITERS][MT_NAME + 4]; // being written or removed: left out
  // so far, for the report
  uint16_t sends, appends, holds, no_answer;
  uint16_t left_out;            // files not listed at the last look
} mt_t;

// the core's status; false: the core running has no player
bool mt_status(const mt_env_t *e, mt_status_t *s);

// call often while the menu core runs: gives it the table when it has none, and
// what has changed
void mt_step(mt_t *t, const mt_env_t *e);

// the menu core is not the one running: nothing is sent until mt_step again
void mt_gone(mt_t *t);

// a file of the folder ("name.qoa") is about to be written, replaced or removed.
// "menu": the menu core is running, and is made to let go of the file first.
void mt_writing(mt_t *t, const mt_env_t *e, const char *file, bool menu);
// that is over (also: a file of this name has appeared, as after a rename)
void mt_written(mt_t *t, const char *file);

// a line of the report
void mt_report(const mt_t *t, char *line, int bytes);
#endif
