/*
  menu_update.h

  When the menu kept in the video board's flash is brought up to date from the
  card's, and which of the two is started.

  The video board starts the menu in its flash. The running menu reads that
  flash and says what its checksum is. If it is not the card's menu, the card's
  is loaded; once that one is running and talking, and only then, it may be
  written into the flash.

  No platform code: mu_platform_t supplies the machine, and the Mac test
  (system/tests/menu_update) stands in for it.
*/
#ifndef MENU_UPDATE_H
#define MENU_UPDATE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "loader_proto.h"
#include "menu_flash.h"

#define MU_KEY           160    // as core_store.h's
#define MU_KEPT          8      // versions whose attempts are remembered
#define MU_MOST_ATTEMPTS 2      // writes of one version, ever
#define MU_IDENT_MS      2000   // a menu has this long to say that it reports
#define MU_READING_MS    60000  // and one that does, this long to read the flash
#define MU_OFFER_MS      30000  // for the menu to show the notice
#define MU_ASK_MS        600000 // for the user to answer
#define MU_NOTICE_MS     6000   // the notice is readable before the screen goes

// what the running menu is
typedef enum {
  MU_FROM_FLASH,        // the board started it itself
  MU_FROM_CARD,         // the card's, loaded from the staged copy "key"
  MU_FROM_ELSEWHERE     // anything else: never written, never replaced
} mu_source_t;

// what the running menu read in the flash
typedef struct {
  uint32_t build;       // its own
  uint32_t crc;         // of the first MF_BYTES of the flash
  uint32_t head;        // of the first MF_HEAD
} mu_ident_t;

typedef struct {
  char key[MU_KEY];
  uint32_t size;
  uint32_t crc;         // computed from its bytes
  uint32_t build;       // from the release's checksum file
  bool published;       // that file names these very bytes
} mu_card_t;

// how the last look at the menu in the flash ended
typedef enum {
  MU_NOT_LOOKED, MU_UP_TO_DATE, MU_UPDATED, MU_WRITING, MU_FAILED,
  MU_INTERRUPTED, MU_DECLINED, MU_TURNED_OFF, MU_NOT_NEWER, MU_NOT_RELEASED,
  MU_NO_REPORT, MU_NEEDS_NO_RESTART, MU_NO_ANSWER, MU_NOT_RECORDED, MU_NOT_RUNNING
} mu_status_t;

typedef struct {
  uint32_t crc;         // the image
  uint8_t attempts;
  uint8_t state;        // MU_WRITING (begun, no end known), _UPDATED, _FAILED,
                        // _DECLINED, _INTERRUPTED (nothing was changed)
  uint8_t spare[2];
} mu_record_t;

// kept on the card: only what was tried, never what the flash holds
typedef struct {
  uint32_t magic;
  uint8_t mode;         // the setting as last seen: a change forgets the rest
  uint8_t next;         // record to use for a new version
  uint8_t spare[2];
  mu_record_t record[MU_KEPT];
  uint32_t check;
} mu_history_t;

// kept in memory for as long as the power is on, also over a restart of the
// software (the caller keeps it; mu_init() makes sense of whatever is there)
typedef struct {
  uint32_t magic;
  uint8_t source;
  char source_key[MU_KEY];
  // the flash, as last read this power on (by a menu or while writing)
  uint8_t flash_known;
  uint32_t flash_crc;
  uint32_t flash_build;         // 0 unknown; only ever from the flash's own menu
  // the card's menu as last summed
  uint8_t card_known;
  uint32_t card_crc, card_build;
  // a write that has ended and is not yet on the card's record
  uint8_t outcome_pending;
  uint8_t outcome;              // mf_result_t
  uint32_t outcome_crc;
  uint8_t status;               // mu_status_t
  // the flash holds no menu that starts: the staged copy of the card's menu is
  // the only one at hand, and nothing else may take its place
  uint8_t flash_missing;
  uint32_t check;
} mu_kept_t;

typedef struct {
  void *ctx;
  uint32_t (*now_ms)(void *ctx);
  // the running menu's report: 0 nothing, 1 it is reading, 2 here it is
  int (*ident)(void *ctx, mu_ident_t *ident);
  int (*mode)(void *ctx);       // the setting: LP_MODE_...
  // false while it is too early to ask the server (the network is joining)
  bool (*ready)(void *ctx);
  // the card's menu, brought up to date from the server first; false: none
  bool (*card_menu)(void *ctx, mu_card_t *card);
  // the copy "key" the running menu was loaded from; false: no longer held
  bool (*staged_menu)(void *ctx, const char *key, mu_card_t *card);
  void (*load_card)(void *ctx);
  bool (*history_load)(void *ctx, mu_history_t *history);
  bool (*history_save)(void *ctx, const mu_history_t *history);
  void (*offer)(void *ctx, int offer);          // LP_OFFER_...
  // false: writing is not possible in this build or setting
  bool (*can_write)(void *ctx);
  // asks for the write; false: another change is under way
  bool (*write)(void *ctx, const mu_card_t *card, uint32_t head_crc);
} mu_platform_t;

typedef struct {
  mu_kept_t *kept;
  const mu_platform_t *p;
  uint8_t phase;
  uint8_t started;              // the menu has been heard in this session
  uint8_t answer;               // LP_UPDATE_... received
  uint32_t since;
  mu_card_t card;
  uint32_t head;
} mu_t;

void mu_init(mu_t *mu, mu_kept_t *kept, const mu_platform_t *platform);
// a menu's session begins
void mu_session(mu_t *mu);
// call often while a menu runs; "listing": its last request was for a list,
// which is what shows that it works
void mu_step(mu_t *mu, bool listing);
// the menu's request LP_UPDATE
void mu_answer(mu_t *mu, uint8_t action);
// a core has been loaded: which menu, if any, runs now
void mu_loaded(mu_t *mu, mu_source_t source, const char *key);
// the flash's menu did not start
void mu_flash_failed(mu_t *mu);
// the write that was asked for has ended
void mu_written(mu_t *mu, uint32_t crc, uint32_t build, mf_result_t result);
// going back to the menu: may the one in the flash be started for the card's?
bool mu_flash_is(const mu_t *mu, uint32_t card_crc);
// the lines for "About": false after the last
bool mu_about(const mu_t *mu, int line, char *to, size_t size);
const char *mu_status_text(mu_status_t status);

#endif
