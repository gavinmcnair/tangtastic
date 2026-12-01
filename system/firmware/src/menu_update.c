// see menu_update.h
#include <stdio.h>
#include <string.h>
#include "menu_update.h"
#include "core_store.h"         // cs_crc32

#define KEPT_MAGIC    0x4d554b31u
#define HISTORY_MAGIC 0x31485546u

// of a session
enum {
  PHASE_LOOK,           // nothing decided yet
  PHASE_OFFERED,        // waiting for the menu to show, or the user to answer
  PHASE_NOTICE,         // the notice is up: the write follows
  PHASE_DONE
};

static uint32_t kept_check(const mu_kept_t *k) {
  return cs_crc32(0, (const uint8_t *)k, offsetof(mu_kept_t, check));
}

static void seal(mu_t *mu) { mu->kept->check = kept_check(mu->kept); }

void mu_init(mu_t *mu, mu_kept_t *kept, const mu_platform_t *platform) {
  memset(mu, 0, sizeof(*mu));
  mu->kept = kept;
  mu->p = platform;
  if(kept->magic != KEPT_MAGIC || kept->check != kept_check(kept)) {
    memset(kept, 0, sizeof(*kept));     // power on: the board started its own
    kept->magic = KEPT_MAGIC;
    kept->source = MU_FROM_FLASH;
    seal(mu);
  }
}

void mu_session(mu_t *mu) {
  mu->phase = PHASE_LOOK;
  mu->started = 0;
  mu->answer = 0;
}

void mu_loaded(mu_t *mu, mu_source_t source, const char *key) {
  mu->kept->source = (uint8_t)source;
  if(source == MU_FROM_FLASH) mu->kept->flash_missing = 0;      // it started
  memset(mu->kept->source_key, 0, MU_KEY);
  if(key) snprintf(mu->kept->source_key, MU_KEY, "%s", key);
  seal(mu);
}

void mu_answer(mu_t *mu, uint8_t action) { mu->answer = action; }

void mu_flash_failed(mu_t *mu) {
  mu->kept->flash_missing = 1;
  seal(mu);
}

void mu_written(mu_t *mu, uint32_t crc, uint32_t build, mf_result_t result) {
  mu_kept_t *k = mu->kept;
  k->outcome_pending = 1;
  k->outcome = (uint8_t)result;
  k->outcome_crc = crc;
  if(result == MF_OK) {
    // read back from the flash itself
    k->flash_known = 1;
    k->flash_crc = crc;
    k->flash_build = build;
    k->flash_missing = 0;
    k->status = MU_UPDATED;
  } else {
    if(MF_DAMAGED(result)) {
      k->flash_known = 0;
      k->flash_missing = 1;
    }
    k->status = MU_FAILED;
  }
  seal(mu);
}

bool mu_flash_is(const mu_t *mu, uint32_t card_crc) {
  return mu->kept->flash_known && mu->kept->flash_crc == card_crc;
}

const char *mu_status_text(mu_status_t s) {
  static const char *const text[] = {
    "NOT LOOKED AT YET", "UP TO DATE", "UPDATED", "BEING WRITTEN",
    "THE UPDATE FAILED", "THE UPDATE WAS CUT SHORT", "NOT UPDATED, AS ASKED",
    "UPDATES ARE OFF", "THE CARD'S IS NOT NEWER", "THE CARD'S HAS NO CHECKSUM",
    "THE MENU CANNOT TELL", "NO UPDATE WITH RESTARTS ON",
    "THE QUESTION WAS NOT ANSWERED", "COULD NOT NOTE THE ATTEMPT",
    "THE CARD'S IS NOT THE ONE RUNNING" };
  return (unsigned)s < sizeof(text) / sizeof(text[0]) ? text[s] : "?";
}

// ---- what has been tried ----------------------------------------------------

static void history_read(mu_t *mu, mu_history_t *h) {
  if(!mu->p->history_load(mu->p->ctx, h) || h->magic != HISTORY_MAGIC ||
     h->check != cs_crc32(0, (const uint8_t *)h, offsetof(mu_history_t, check)) ||
     h->next >= MU_KEPT) {
    memset(h, 0, sizeof(*h));
    h->magic = HISTORY_MAGIC;
  }
}

static bool history_write(mu_t *mu, mu_history_t *h) {
  h->check = cs_crc32(0, (const uint8_t *)h, offsetof(mu_history_t, check));
  return mu->p->history_save(mu->p->ctx, h);
}

static mu_record_t *record(mu_history_t *h, uint32_t crc, bool make) {
  for(int i = 0; i < MU_KEPT; i++)
    if(h->record[i].attempts + h->record[i].state && h->record[i].crc == crc)
      return &h->record[i];
  if(!make) return NULL;
  mu_record_t *r = &h->record[h->next];
  h->next = (uint8_t)((h->next + 1) % MU_KEPT);
  memset(r, 0, sizeof(*r));
  r->crc = crc;
  return r;
}

// puts the end of a write on record, once the card can be reached again
static void note_outcome(mu_t *mu) {
  mu_kept_t *k = mu->kept;
  if(!k->outcome_pending) return;
  mu_history_t h;
  history_read(mu, &h);
  mu_record_t *r = record(&h, k->outcome_crc, true);
  if(!r->attempts) r->attempts = 1;
  mf_result_t result = (mf_result_t)k->outcome;
  // a link or a busy chip may be right another day; anything else is not tried
  // again
  r->state = result == MF_OK ? MU_UPDATED :
             result == MF_NO_LINK || result == MF_BUSY ? MU_INTERRUPTED : MU_FAILED;
  if(history_write(mu, &h)) {
    k->outcome_pending = 0;
    seal(mu);
  }
}

// ---- deciding ---------------------------------------------------------------

static void finish(mu_t *mu, mu_status_t status) {
  mu->phase = PHASE_DONE;
  // a write that has just ended says more than "up to date"
  if(!(mu->kept->status == MU_UPDATED && status == MU_UP_TO_DATE)) {
    mu->kept->status = (uint8_t)status;
    seal(mu);
  }
}

static void withdraw(mu_t *mu, mu_status_t status) {
  mu->p->offer(mu->p->ctx, LP_OFFER_NONE);
  finish(mu, status);
}

static int mode_now(mu_t *mu) {
  int mode = mu->p->mode(mu->p->ctx);
  return mode >= LP_MODE_AUTO && mode <= LP_MODE_OFF ? mode : LP_MODE_UNSET;
}

static void note_card(mu_t *mu, const mu_card_t *card) {
  mu->kept->card_known = 1;
  mu->kept->card_crc = card->crc;
  mu->kept->card_build = card->published ? card->build : 0;
  seal(mu);
}

// The menu in the flash is running, or was started: is it the card's?
static void look_from_flash(mu_t *mu, int said, const mu_ident_t *ident) {
  bool have = said == 2;
  mu_kept_t *k = mu->kept;
  if(have) {
    // this menu is what the flash holds, so its build is the flash's
    if(!k->flash_known || k->flash_crc != ident->crc || ident->build > k->flash_build)
      k->flash_build = ident->build;
    k->flash_known = 1;
    k->flash_crc = ident->crc;
    seal(mu);
  }
  if(!mu->p->ready(mu->p->ctx)) return;
  if(!have && mu->p->now_ms(mu->p->ctx) - mu->since <
              (said ? MU_READING_MS : MU_IDENT_MS)) return;
  if(!mu->p->card_menu(mu->p->ctx, &mu->card)) {
    finish(mu, MU_NOT_LOOKED);          // the card has none: stay
    return;
  }
  note_card(mu, &mu->card);
  if(have && ident->crc == mu->card.crc) {
    finish(mu, MU_UP_TO_DATE);          // the same: nothing is loaded
    return;
  }
  finish(mu, (mu_status_t)k->status);
  mu->p->load_card(mu->p->ctx);
}

// The card's menu is running and talking: should it go into the flash?
static void look_from_card(mu_t *mu, const mu_ident_t *ident) {
  mu_kept_t *k = mu->kept;
  if(!k->flash_known || k->flash_crc != ident->crc) k->flash_build = 0;
  k->flash_known = 1;
  k->flash_crc = ident->crc;
  seal(mu);
  if(!mu->p->staged_menu(mu->p->ctx, k->source_key, &mu->card)) {
    finish(mu, MU_NOT_LOOKED);
    return;
  }
  note_card(mu, &mu->card);
  mu_history_t h;
  history_read(mu, &h);
  int mode = mode_now(mu);
  bool changed = false;
  if(h.mode != mode) {
    // choosing again is how a version that was given up is tried again
    if(h.mode) memset(h.record, 0, sizeof(h.record));
    h.mode = (uint8_t)mode;
    changed = true;
  }
  mu_record_t *r = record(&h, mu->card.crc, false);
  if(ident->crc == mu->card.crc) {
    k->flash_missing = 0;               // it holds this very menu
    seal(mu);
    if(r && r->state == MU_WRITING) {   // it was cut short after the end
      r->state = MU_UPDATED;
      changed = true;
    }
    if(changed) history_write(mu, &h);
    finish(mu, MU_UP_TO_DATE);
    return;
  }
  if(changed) history_write(mu, &h);

  if(mode == LP_MODE_OFF) finish(mu, MU_TURNED_OFF);
  else if(!mu->p->can_write(mu->p->ctx)) finish(mu, MU_NEEDS_NO_RESTART);
  else if(!mu->card.published || mu->card.size != MF_BYTES) finish(mu, MU_NOT_RELEASED);
  // the menu that is talking must be the one that would be written, whatever
  // is believed about how it came to run
  else if(ident->build != mu->card.build) finish(mu, MU_NOT_RUNNING);
  else if(k->flash_build && mu->card.build <= k->flash_build) finish(mu, MU_NOT_NEWER);
  else if(r && r->state == MU_DECLINED) finish(mu, MU_DECLINED);
  else if(r && (r->state == MU_FAILED || r->attempts >= MU_MOST_ATTEMPTS))
    finish(mu, MU_FAILED);
  else {
    mu->head = ident->head;
    mu->answer = 0;
    mu->since = mu->p->now_ms(mu->p->ctx);
    mu->phase = PHASE_OFFERED;
    mu->p->offer(mu->p->ctx, mode == LP_MODE_ASK ? LP_OFFER_ASK : LP_OFFER_NOTICE);
  }
}

static void offered(mu_t *mu) {
  uint32_t now = mu->p->now_ms(mu->p->ctx);
  int mode = mode_now(mu);
  uint8_t answer = mu->answer;
  mu->answer = 0;
  // in "ask" only the question's own answer will do
  if((answer == LP_UPDATE_YES && mode == LP_MODE_ASK) ||
     (answer == LP_UPDATE_SHOWN && mode == LP_MODE_AUTO)) {
    mu->phase = PHASE_NOTICE;
    mu->since = now;
    return;
  }
  if(answer == LP_UPDATE_NO && mode == LP_MODE_ASK) {
    // "not now" to a repair is not remembered: it is asked again next time
    if(!mu->kept->flash_missing) {
      mu_history_t h;
      history_read(mu, &h);
      record(&h, mu->card.crc, true)->state = MU_DECLINED;
      history_write(mu, &h);
    }
    withdraw(mu, MU_DECLINED);
    return;
  }
  if(now - mu->since > (mode == LP_MODE_ASK ? MU_ASK_MS : MU_OFFER_MS))
    withdraw(mu, MU_NO_ANSWER);
}

static void begin_write(mu_t *mu) {
  if(mu->p->now_ms(mu->p->ctx) - mu->since < MU_NOTICE_MS) return;
  mu_card_t card;
  if(mode_now(mu) == LP_MODE_OFF ||
     !mu->p->staged_menu(mu->p->ctx, mu->kept->source_key, &card) ||
     !card.published || card.crc != mu->card.crc) {
    withdraw(mu, MU_NOT_LOOKED);
    return;
  }
  // noted on the card before it begins: whatever happens next, it is counted
  mu_history_t h, back;
  history_read(mu, &h);
  mu_record_t *r = record(&h, card.crc, true);
  mu_record_t before = *r;
  r->attempts++;
  r->state = MU_WRITING;
  if(!history_write(mu, &h) || (history_read(mu, &back), memcmp(&back, &h, sizeof(h)))) {
    withdraw(mu, MU_NOT_RECORDED);      // without the note it might go on for ever
    return;
  }
  finish(mu, MU_WRITING);
  if(!mu->p->write(mu->p->ctx, &card, mu->head)) {
    *r = before;
    history_write(mu, &h);
    withdraw(mu, MU_NOT_LOOKED);
  }
}

void mu_step(mu_t *mu, bool listing) {
  if(!mu->started) {
    if(!listing) return;                // not yet heard from
    mu->started = 1;
    mu->since = mu->p->now_ms(mu->p->ctx);
    mu->p->offer(mu->p->ctx, LP_OFFER_NONE);
    note_outcome(mu);
  }
  switch(mu->phase) {
  case PHASE_LOOK: {
    if(!listing) return;
    mu_ident_t ident;
    int said = mu->p->ident(mu->p->ctx, &ident);
    if(mu->kept->source == MU_FROM_FLASH) look_from_flash(mu, said, &ident);
    else if(mu->kept->source == MU_FROM_CARD) {
      if(said == 2) look_from_card(mu, &ident);
      else if(mu->p->now_ms(mu->p->ctx) - mu->since >
              (said ? MU_READING_MS : MU_IDENT_MS))
        finish(mu, MU_NO_REPORT);
    } else
      mu->phase = PHASE_DONE;
  } break;
  case PHASE_OFFERED:
    offered(mu);
    break;
  case PHASE_NOTICE:
    begin_write(mu);
    break;
  }
}

bool mu_about(const mu_t *mu, int line, char *to, size_t size) {
  const mu_kept_t *k = mu->kept;
  switch(line) {
  case 0:
    if(!k->flash_known) snprintf(to, size, "MENU INSTALLED: NOT READ");
    else {
      uint32_t build = k->flash_build;
      if(!build && k->card_known && k->card_crc == k->flash_crc) build = k->card_build;
      if(build) snprintf(to, size, "MENU INSTALLED: BUILD %lu, %08lX",
                         (unsigned long)build, (unsigned long)k->flash_crc);
      else snprintf(to, size, "MENU INSTALLED: BUILD ?, %08lX",
                    (unsigned long)k->flash_crc);
    }
    return true;
  case 1:
    if(!k->card_known) snprintf(to, size, "MENU ON CARD: NOT READ");
    else if(k->card_build)
      snprintf(to, size, "MENU ON CARD: BUILD %lu, %08lX",
               (unsigned long)k->card_build, (unsigned long)k->card_crc);
    else snprintf(to, size, "MENU ON CARD: BUILD ?, %08lX",
                  (unsigned long)k->card_crc);
    return true;
  case 2:
    if(!k->flash_known || !k->card_known) snprintf(to, size, "THE TWO: NOT COMPARED");
    else snprintf(to, size, k->flash_crc == k->card_crc ? "THE TWO MATCH"
                                                        : "THE TWO DIFFER");
    return true;
  case 3:
    snprintf(to, size, "BUILT-IN MENU: %s", mu_status_text((mu_status_t)k->status));
    return true;
  case 4:
    if(!k->outcome_pending && k->status != MU_FAILED) return false;
    if(k->outcome == MF_OK) return false;
    snprintf(to, size, "LAST WRITE: %s", mf_result_text((mf_result_t)k->outcome));
    return true;
  }
  return false;
}
