/* The menu's music, the program's part: which track, the controls and the line
 * that says what plays. The core does the playing (rtl/music_player.v).
 * Hardware access goes through the hal_music_ functions, so this runs on the
 * Mac too (test_menu.c). */
#ifndef MUSIC_H
#define MUSIC_H

#include <stdint.h>

#define MUSIC_MOST      512     /* tracks in the core's table */
#define MUSIC_HISTORY   32      /* how far "previous" goes back */
#define MUSIC_LINE      128     /* the line, with its 0: the scroller takes all */
#define MUSIC_NAME      96

#define MUSIC_FAIL_SHOWN  180   /* frames a failure stays before the next track, */
#define MUSIC_FAIL_LONG   600   /* after this many in a row: */
#define MUSIC_FAIL_MANY   4

/* the player's registers (rtl/music_player.v) */
enum { MR_STATUS, MR_CONTROL, MR_PLAY, MR_NEXT, MR_TABLE, MR_ADDRESS, MR_DATA,
       MR_BUFFER };
/* its states */
enum { MS_NOTHING, MS_ENTRY, MS_BUFFERING, MS_PLAYING, MS_PAUSED, MS_ENDED,
       MS_FAILED };

/* the controls, one bit each, as held now */
#define MUSIC_PREVIOUS  1
#define MUSIC_NEXT      2
#define MUSIC_PAUSE     4
#define MUSIC_ONOFF     8

typedef struct {
    uint8_t table;              /* the core has one */
    uint8_t generation;
    uint16_t count;
    uint8_t off, paused, started;       /* started: sound has been on: HDMI */
    uint8_t held;               /* controls at the last look */
    int16_t current, upcoming;  /* -1: none */
    uint8_t next_written;       /* the core holds "upcoming" as the next */
    int8_t way;                 /* of the last change, for after a failure */
    uint8_t failures, failing;
    uint32_t failed_at;
    uint32_t random;
    /* the order: shuffled, every track once a round */
    uint32_t played[MUSIC_MOST / 32];
    uint16_t history[MUSIC_HISTORY];    /* oldest first; history[at] plays */
    uint8_t kept, at;
    int16_t last;
    /* the line */
    int16_t named;              /* whose name is in "name"; -1: none */
    char name[MUSIC_NAME];
    char line[MUSIC_LINE];
} music_t;

uint32_t hal_music_read(int reg);
void hal_music_write(int reg, uint32_t value);
uint32_t hal_random(void);      /* some bits that differ from start to start */

void music_init(music_t *m);
/* call as often as possible; 1 if the line has changed */
int music_poll(music_t *m, unsigned controls, uint32_t frames);
/* music is there to be controlled: on, and tracks known */
int music_on(const music_t *m);

#endif
