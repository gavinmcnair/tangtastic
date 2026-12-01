// See music_pace.h.
#include "music_pace.h"

void music_pace_start(music_pace_t *p, uint32_t now_ms) {
  p->since = now_ms;
  p->bytes = 0;
}

void music_pace_took(music_pace_t *p, uint32_t bytes) { p->bytes += bytes; }

uint32_t music_pace_wait(music_pace_t *p, uint32_t now_ms) {
  if(p->bytes < MUSIC_PACE_STEP) return 0;
  uint32_t due = (uint32_t)(((uint64_t)p->bytes * 1000u + MUSIC_PACE_RATE - 1) /
                            MUSIC_PACE_RATE);
  uint32_t taken = now_ms - p->since;
  if(taken < due) return due - taken;
  music_pace_start(p, now_ms);
  return 0;
}
