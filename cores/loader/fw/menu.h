/* The menu: folders as scrolling lists on a text screen of up to 80x36.
 *
 * It asks the Pico for each folder, and for a chosen game to be started,
 * through the sectors of a small file in drive A (loader_proto.h). Every game
 * is marked as on the card or on the network.
 *
 * All hardware access goes through the hal_ functions, so this code also runs
 * on the Mac (test_menu.c). */
#ifndef MENU_H
#define MENU_H

#include <stdint.h>
#include "loader_proto.h"
#include "music.h"
#include "visuals_built.h"

/* the whole picture; on a smaller screen the menu keeps to its top left */
#define COLS            80
#define ROWS            36
#define LIST_TOP        4       /* first row of the list */
#define LIST_ROWS       (ROWS - 9)  /* on the whole picture */
#define ACCENT          0x80    /* add to a character for the second colour */

#define SECTOR          512

#define BUTTON_RIGHT    1
#define BUTTON_LEFT     2
#define BUTTON_DOWN     4
#define BUTTON_UP       8
#define BUTTON_SELECT   16
#define BUTTON_BACK     32
#define BUTTON_CAPITALS 64      /* on-screen keyboard: left shoulder, Select */
#define BUTTON_NUMBERS  128     /* right shoulder, Start */
#define BUTTON_KEYS     256     /* space, pad X: the list of keys */
/* the music's: F3 or the left shoulder (which is also "capitals"), F4 or the
 * right one, F6 or Start (both also "numbers"), F5 */
#define BUTTON_PREVIOUS 512
#define BUTTON_NEXT     1024
#define BUTTON_PAUSE    2048
#define BUTTON_ONOFF    4096
/* V or the right trigger: the visualisation now, or the next one */
#define BUTTON_SHOW     8192
#define BUTTON_SHOW_BACK 16384  /* the left trigger: the same, or the one before */
#define BUTTON_DELETE   32768   /* Delete or Backspace, while typing */

#define REPEAT_AFTER    24      /* frames a held direction waits, */
#define REPEAT_EVERY    4       /* then repeats at this interval, */
#define REPEAT_FAST     90      /* after this long twice as fast; */
#define REPEAT_PAGE     12      /* the interval for pages */

#define STATUS_EVERY    120     /* frames between looks at the status */
#define PICO_SILENT     180     /* frames of silence: the Pico is not there */
#define STATUS_SOON     30      /* after its return, frames before looking */
#define QUIET_FRAMES    24      /* a list or page this quick shows no notice */
#define SCROLL_AFTER    60      /* frames before a long name moves, */
#define SCROLL_EVERY    10      /* and between its steps */

#define MAX_ENTRIES     (LP_MAX_ENTRIES + 1)    /* in one folder, and "back" */
#define MAX_DEPTH       6
#define NAME_SIZE       64
#define TITLE_SIZE      40

#define ANSWER_WITHIN   600     /* frames before the Pico counts as silent */
#define GIVE_UP_AFTER   3600    /* frames of unchanged "busy" */
#define LOOK_EVERY      6       /* frames between looks at the reply */
#define PAGE_AGAIN      60      /* frames before a live page is asked again */
#define LONG_PRESS      45      /* frames a delete is held to empty the line */
#define TYPING_AGAIN    8       /* sooner while something is being typed */
#define KEY_QUEUE       24      /* keys waiting to be sent */

#define HOLD_TO_WRITE   120     /* frames fire is held to write the flash */

enum { STATE_WAITING, STATE_LIST, STATE_LOADING, STATE_ERROR, STATE_FETCHING,
       STATE_CONFIRM, STATE_WRITING, STATE_SETTINGS, STATE_PAGE,
       STATE_UPDATE_ASK, STATE_UPDATE_NOTICE, STATE_KEYS };

#define NOTICE_FRAMES   3600    /* a notice nothing came of is given up */
#define IDENT_PIECE     2048    /* of the flash, read between looks at all else */

#ifndef MENU_BUILD
#define MENU_BUILD 0            /* fw/build.sh: from loader/BUILD_NUMBER */
#endif

/* the screen size setting: what the screen says about itself, or one of these
 * (the order is the order they are stepped through) */
enum { SIZE_AUTO, SIZE_FULL, SIZE_1024X768, SIZE_1024X600, SIZE_800X480,
       SIZE_COUNT };

/* which games the lists show (kept in the settings; the order is the order
 * Select or F2 steps through) */
enum { FILTER_ALL, FILTER_INSTALLED, FILTER_NOT_INSTALLED, FILTER_COUNT };

typedef struct {
    uint8_t index;              /* the entry of the Pico's listing */
    uint8_t tag;                /* 'D' folder, 'U' back, 'F' file,
                                   'S' the settings */
    uint8_t where;              /* LP_ON_CARD, LP_ON_SERVER */
    uint8_t disks;              /* 2: a two disk game, listed once */
    uint16_t games;             /* a system: games on the card */
    char name[NAME_SIZE];
    char type[6];               /* file extension */
} entry_t;

typedef struct {
    int state;
    int count, selected, top;   /* entries, cursor, first one shown */
    int depth;
    struct {
        char folder[LP_PATH_SIZE];
        int selected, top;
        char title[TITLE_SIZE];
    } path[MAX_DEPTH];
    uint16_t held;
    uint32_t held_since, repeated_at;
    uint32_t started;           /* frame the waiting began */
    int told_waiting;
    unsigned mounts;
    uint8_t offline;            /* the server did not answer the Pico */
    uint8_t filter;             /* FILTER_... */
    uint8_t total, listing_flags;       /* the listing on the disk */
    uint8_t sequence, heard, restore;
    uint8_t asked;              /* LP_LIST, LP_LAUNCH or LP_PIECE */
    /* a launch that wants files in the board's flash */
    uint16_t game;              /* the entry being launched */
    uint8_t need;               /* files already seen to */
    uint16_t piece;             /* which part of the file is coming */
    uint32_t address, size, crc;
    uint8_t armed;              /* fire has been let go on the question */
    uint8_t holding;
    uint32_t held_from;
    uint32_t asked_at, looked_at;
    char said[LP_MESSAGE_SIZE]; /* the Pico's latest message */
    uint8_t screen_choice;      /* the setting */
    uint8_t setting;            /* the settings' cursor row */
    uint16_t screen_width, screen_height;   /* as the screen says; 0 unknown */
    uint8_t forget;             /* the setting: do not remember the place */
    uint8_t resume;             /* returning to it: 1 system, 2 game */
    char last_system[NAME_SIZE], last_game[NAME_SIZE];
    /* a page of the settings, from the Pico */
    uint8_t page, action;       /* which, and what it is to do */
    uint8_t lines, cursor, page_top;        /* cursor: 0 is "back" */
    uint8_t board[LP_BOARD_BYTES];
    uint32_t spare;                     /* program memory not used; main.c */
    uint8_t live, again;        /* a page that changes; asking for it again */
    /* the on-screen keyboard, for a page with a line being typed */
    uint8_t has_entry, editing, shifted, key_row, key_col;
    uint8_t clearing;                   /* emptying the line */
    uint8_t delete_key, delete_down;    /* Delete is down; a delete is held (1),
                                           and has been held long (2) */
    uint32_t delete_since;
    uint8_t queue[KEY_QUEUE], queued;
    uint32_t page_at;           /* when it was last shown or asked for */
    struct { uint8_t kind, action; char text[LP_LINE_WIDTH + 2]; }
        line[LP_PAGE_LINES];
    uint8_t quiet;              /* waiting, with the old screen still up */
    uint32_t quiet_since;
    /* the status bar, as the Pico last wrote it */
    uint8_t status_known, status_flags;
    uint8_t answering;          /* the Pico, as heard on its bus */
    char ip[LP_ADDRESS_SIZE], network[LP_NETWORK_SIZE];
    uint32_t status_at;         /* when it was last looked at */
    music_t music;              /* what plays, and its line */
    /* the list of keys: where it was opened, and its first row shown */
    uint8_t keys_from, keys_top;
    char page_title[TITLE_SIZE];    /* of the page behind it */
    int scrolled;               /* characters the selected name has moved */
    uint32_t scroll_at;         /* when it next does */
    /* the menu in the board's flash */
    uint32_t ident_at;          /* bytes of the flash read so far */
    uint32_t ident_crc, ident_head;
    uint8_t ident_told;         /* the Pico has been told on this mount */
    uint8_t update_mode;        /* the setting, as stored: 0 never chosen */
    uint8_t offer;              /* LP_OFFER_..., from the status sector */
    uint8_t answered;           /* the offer now made has had its answer */
    uint32_t notice_at;
    entry_t entry[MAX_ENTRIES];
    uint8_t buffer[SECTOR];
} menu_t;

/* provided by the platform; sector numbers are positions in drive A's file */
int  hal_disk_read(uint32_t sector, uint8_t *into);          /* 0 = done */
int  hal_disk_write(uint32_t sector, const uint8_t *from);
void hal_put(int row, int col, uint8_t cell);
void hal_bar(int row);                                       /* -1 = none */
void hal_bar_slide(int row);    /* the same, moving there from where it is */
/* the scroller (rtl/scroller.v): character "at" of its message, and what it
 * shows: BANNER_ON(top row, characters) with BANNER_AGAIN flipped to start the
 * message again; without BANNER_SHOWN, nothing */
#define BANNER_MOST     384
#define BANNER_ROWS     4
#define BANNER_SPEED    4       /* pixels a frame */
#define BANNER_SHOWN    0x80000000u
#define BANNER_AGAIN    0x40000000u
#define BANNER_ON(top, n) (BANNER_SHOWN | (uint32_t)BANNER_SPEED << 16 | \
                           (uint32_t)(n) << 6 | (uint32_t)(top))
enum { FX_WAVE, FX_BOUNCE, FX_TALL, FX_RIPPLE, FX_FLIP,     /* a character's */
       FX_TITLE, FX_PATH };                                  /* at the top */
void hal_banner(int at, uint8_t character, uint8_t effect);
void hal_banner_set(uint32_t value);
/* the top scroller: its message is characters BANNER_MOST on of the same
 * memory; TOP_ON(characters), or 0 for none. The core moves it, every frame by
 * the speed last given (4096ths of a pixel, either way), so that it is smooth
 * however busy the program is; with TOP_PLACE it also goes to the pixel given */
#define TOP_MOST        128
#define TOP_ON(n)       (BANNER_SHOWN | (uint32_t)(n) << 12)
#define TOP_PLACE       (1u << 30)
void hal_top_set(uint32_t value);
void hal_top_speed(int32_t speed);
/* the ball plane's next picture (balls.h): the balls and their four colours,
 * which the core takes up between pictures; and whether it has taken the last */
void hal_balls(const uint32_t *ball, const uint32_t *colour);
int hal_balls_taken(void);

/* what the core does (rtl/cpu_system.v), for the Mac's stand-ins */
typedef struct { uint32_t set, at; int32_t speed; } top_motion_t;
static inline void top_motion_set(top_motion_t *m, uint32_t value)
{
    m->set = value;
    if (value & TOP_PLACE)
        m->at = (value & 4095u) << 12;
}
static inline uint32_t top_motion_at(const top_motion_t *m)
{
    return (m->set & (BANNER_SHOWN | 255u << 12)) | m->at >> 12;
}
static inline uint32_t top_motion_frame(top_motion_t *m)
{
    int32_t round = (int32_t)(m->set >> 12 & 255) << 17;
    int32_t at = (int32_t)m->at + m->speed;
    if (at < 0)
        at += round;
    else if (at >= round)
        at -= round;
    m->at = (uint32_t)at & 0xffffff;
    return top_motion_at(m);
}
/* the picture's brightness (rtl/text_video.v): the menu's and the
 * visualisation's, 0..16 each */
#define VISUAL(menu, effect)    ((uint32_t)(menu) | (uint32_t)(effect) << 5)
#define VISUAL_KIND(k)          ((uint32_t)(k) << 10)
/* 0 copper bars; 1 stars, the music's levels in front of them; 2 plasma;
 * 3 oscilloscope; 4 kaleidoscope; 5 ridges; 6 twister; 7 a plane of balls.
 * 1, 3 and 5 follow the music */
#define VISUAL_KINDS            8
#define SHOW_FRAMES             1800    /* half a minute of one, then the next */
/* longer for some: the plane of balls for one whole loop of its five shapes
 * (53 s; BALLS_LOOP of sim/visuals_model.h), the kaleidoscope five seconds
 * more */
#define SHOW_FOR(kind)          ((kind) == 7 ? 3200u : \
                                 SHOW_FRAMES + ((kind) == 4 ? 300u : 0u))
void hal_visual(uint32_t value);
#define IDLE_FRAMES     600     /* ten seconds on the list, then the show */
extern uint32_t menu_idle_after;        /* IDLE_FRAMES; the checks change it */
extern uint8_t menu_show_kind;          /* the visualisation up, or next */
int  hal_pico_quiet(void);      /* frames since the Pico last spoke */
/* the board's flash; erase and program return 0 when done */
uint32_t hal_flash_crc(uint32_t address, uint32_t size);     /* zlib's CRC32 */
/* the same, continued from "crc" (start with 0); reads */
uint32_t hal_flash_crc_part(uint32_t crc, uint32_t address, uint32_t size);
int  hal_flash_blank(uint32_t address, uint32_t size);
void hal_board_id(uint8_t *to);     /* LP_BOARD_BYTES bytes */
int  hal_flash_erase(uint32_t address);                      /* a 64 KB block */
int  hal_flash_program(uint32_t address, const uint8_t *from, int count);
                                                             /* up to a page */
/* the first 128 bytes of what the screen says about itself (EDID); 0 = read */
int  hal_screen_edid(uint8_t *edid);

void menu_init(menu_t *menu, uint16_t held, uint32_t frames);

/* call as often as possible: buttons now down, frame counter (60 a second),
 * whether drive A holds a file and how often that has changed */
void menu_poll(menu_t *menu, uint16_t buttons, uint32_t frames,
               int mounted, unsigned mounts);

#endif
