// How fast the music folder is fetched: held back, so that the card has time
// left for the menu core, which reads the track it plays from it, and for the
// menu (loader/DESIGN.md, "Fetching"). Asked before each piece is read from
// the network; the answer is how long to wait first. Plain C.
#ifndef MUSIC_PACE_H
#define MUSIC_PACE_H
#include <stdint.h>

#define MUSIC_PACE_RATE  (256u * 1024u) // bytes a second at most
#define MUSIC_PACE_STEP  4096u          // taken at once, then waited for
#define MUSIC_PACE_AGAIN 20u            // longest sleep before looking again

typedef struct {                        // all zero: a fresh start
  uint32_t since, bytes;                // of the step that runs
} music_pace_t;

void music_pace_start(music_pace_t *p, uint32_t now_ms);
// "bytes" have been read from the network
void music_pace_took(music_pace_t *p, uint32_t bytes);
// ms to wait before reading more, 0: go on. Time waited beyond the step's is not
// made up for.
uint32_t music_pace_wait(music_pace_t *p, uint32_t now_ms);
#endif
