#include "menu.h"
#include "balls.h"

static uint32_t now;            /* the frame of the call being handled */
static int cols = COLS, rows = ROWS;    /* the part of the picture in use */

/* ---- the screen's size --------------------------------------------------- */

static const struct { const char *name; uint16_t width, height; }
    sizes[SIZE_COUNT] = {
    { "AUTO", 0, 0 },
    { "1280X720 OR MORE", 1280, 720 },
    { "1024X768", 1024, 768 },
    { "1024X600", 1024, 600 },
    { "800X480", 800, 480 },
};

/* The picture is 1280x720 in cells of 16 by 20. A screen smaller than that is
 * taken to show its top left, so the menu is laid out in that part. A size
 * that is unknown, or too small to hold the menu, gives the whole picture. */
static void fit(const menu_t *menu)
{
    int width = sizes[menu->screen_choice].width;
    int height = sizes[menu->screen_choice].height;
    if (menu->screen_choice == SIZE_AUTO) {
        width = menu->screen_width;
        height = menu->screen_height;
    }
    cols = COLS;
    rows = ROWS;
    if (width < 800 || height < 480)
        return;
    if (width / 16 < COLS)
        cols = width / 16;
    if (height / 20 < ROWS)
        rows = height / 20;
}

/* the size of the picture the screen prefers, from its EDID */
static void ask_screen(menu_t *menu)
{
    const uint8_t *e = menu->buffer;
    menu->screen_width = menu->screen_height = 0;
    if (hal_screen_edid(menu->buffer) || !(e[54] | e[55]))
        return;
    menu->screen_width = (uint16_t)(e[56] | (e[58] & 0xf0) << 4);
    menu->screen_height = (uint16_t)(e[59] | (e[61] & 0xf0) << 4);
}

static int list_rows(void)
{
    return rows - 9;
}

/* a row of the 36 row layout, on the screen in use */
static int middle(int row)
{
    return row + (rows - ROWS) / 2;
}

/* ---- the picture --------------------------------------------------------- */

/* The core shows its text memory while that is being written, so anything
 * blanked and then written again can be seen blank: flicker. All drawing is
 * therefore done in a copy, and show() then writes the cells that differ from
 * what is up. A cell that does not change is never touched, and one that does
 * goes straight to its new character. The bar and the status row's shading are
 * held back with the text.
 *
 * show() ends every call from outside. It is also called before anything slow
 * (reading the flash back) or anything the screen has to precede. */
static uint8_t drawn[ROWS][COLS];       /* the picture as it is to be */
static uint8_t shown[ROWS][COLS];       /* as the screen has it */
static uint8_t touched[ROWS];           /* rows drawn on since the last show() */
static uint8_t unknown;                 /* what the screen holds: write it all */
enum { BAR_AS_IT_IS, BAR_JUMPS, BAR_SLIDES };
static int bar_row;
static uint8_t bar_moves;

/* the scroller's message and register. The message has no copy of what is
 * shown (the program's memory is short): a sum of it says whether it changed */
static uint8_t message_text[BANNER_MOST], message_effect[BANNER_MOST];
static uint32_t banner_wanted, banner_shown, message_sum;
static int message_length, message_about;

/* the top scroller: its message, and how it is moving, which the program says
 * frame by frame: it wanders, turning round now and then */
static uint8_t top_text[TOP_MOST], top_effect[TOP_MOST];
static uint32_t top_sum, top_shown, top_seed, top_moved, top_until;
static int top_length, top_visible;
static int32_t top_speed_shown;
/* the ball plane's (move_balls) */
static uint32_t ball_next[BALLS], ball_colour[4];
static uint32_t balls_clock, balls_from;
static uint8_t balls_on;
/* and of those: a frame (speed, and the speed it is making for), and a frame
 * each frame (push) */
static int32_t top_speed, top_aim, top_push;
static int top_way;

/* the show: after a time with nobody at the list, the menu fades out and the
 * visualisation in; a button brings the menu back, and does nothing else */
uint32_t menu_idle_after = IDLE_FRAMES;
static uint32_t idle_since, faded_at, visual_shown;
static int show_depth;          /* 0 the menu .. 16 dark .. 32 the show */
static uint8_t waking, demo;    /* demo: the top says so, and what ends it */
/* which visualisation, whether it is going dark for the next, and since when it
 * has been fully up */
uint8_t menu_show_kind;
static uint16_t show_keys;              /* V and the triggers as they were */
static uint8_t swap_back;               /* the swap goes to the one before */
static uint8_t swapping;
static uint32_t shown_since;

static void put(int row, int col, uint8_t cell)
{
    if ((unsigned)row >= ROWS || (unsigned)col >= COLS) {
        hal_put(row, col, cell);        /* never: test_menu.c says if it is */
        return;
    }
    drawn[row][col] = cell;
    touched[row] = 1;
}

static void set_bar(int row)
{
    bar_row = row;
    bar_moves = BAR_JUMPS;
}

static void slide_bar(int row)
{
    bar_row = row;
    bar_moves = BAR_SLIDES;
}

static void show(void)
{
    /* the core takes these up between frames: before the text, which is
     * quickly written */
    if (bar_moves == BAR_JUMPS)
        hal_bar(bar_row);
    else if (bar_moves == BAR_SLIDES)
        hal_bar_slide(bar_row);
    bar_moves = BAR_AS_IT_IS;
    for (int row = 0; row < ROWS; row++) {      /* downwards, as the beam goes */
        if (!touched[row] && !unknown)
            continue;
        touched[row] = 0;
        for (int col = 0; col < COLS; col++) {
            uint8_t cell = drawn[row][col];
            if (cell != shown[row][col] || unknown) {
                shown[row][col] = cell;
                hal_put(row, col, cell);
            }
        }
    }
    uint32_t sum = (uint32_t)message_length;
    for (int i = 0; i < message_length; i++)
        sum = (sum << 5) + sum + (uint32_t)(message_text[i] | message_effect[i] << 8);
    if (sum != message_sum || unknown) {
        message_sum = sum;
        for (int i = 0; i < message_length; i++)
            hal_banner(i, message_text[i], message_effect[i]);
    }
    uint32_t place = 0;
    sum = (uint32_t)top_length;
    for (int i = 0; i < top_length; i++)
        sum = (sum << 5) + sum + (uint32_t)(top_text[i] | top_effect[i] << 8);
    if (sum != top_sum || unknown) {
        if (sum != top_sum) {       /* somewhere new: its name in view */
            place = TOP_PLACE | (uint32_t)((top_length << 5) - 64);
            top_speed = top_aim = 6144;
            top_push = 0;
            top_way = 1;
            top_until = now + 240;
        }
        top_sum = sum;
        for (int i = 0; i < top_length; i++)
            hal_banner(BANNER_MOST + i, top_text[i], top_effect[i]);
    }
    uint32_t top = top_visible && top_length ? TOP_ON(top_length) : 0;
    if (top != top_shown || place || unknown) {
        top_shown = top;
        hal_top_set(top | place);
    }
    int32_t speed = top ? top_speed : 0;
    if (speed != top_speed_shown || unknown) {
        top_speed_shown = speed;
        hal_top_speed(speed);
    }
    uint32_t visual = VISUAL(show_depth < 16 ? 16 - show_depth : 0,
                             show_depth > 16 ? show_depth - 16 : 0);
    if (show_depth > 16)
        visual |= VISUAL_KIND(menu_show_kind);
    if (visual != visual_shown || unknown) {
        visual_shown = visual;
        hal_visual(visual);
    }
    if (banner_wanted != banner_shown || unknown) {     /* after its text */
        banner_shown = banner_wanted;
        hal_banner_set(banner_wanted);
    }
    unknown = 0;
}

/* ---- text ---------------------------------------------------------------- */

static void print_clipped(int row, int col, int end, const char *text, uint8_t colour)
{
    while (*text && col < end)
        put(row, col++, (uint8_t)((*text++ & 0x7f) | colour));
}

static void print(int row, int col, const char *text, uint8_t colour)
{
    print_clipped(row, col, cols, text, colour);
}

static int length(const char *text)
{
    int n = 0;
    while (text[n])
        n++;
    return n;
}

static void print_right(int row, int end, const char *text, uint8_t colour)
{
    print(row, end - length(text), text, colour);
}

/* in the middle of the screen; text too wide for it goes on a second line */
static void centre(int row, const char *text, uint8_t colour)
{
    int n = length(text), room = cols - 2;
    if (n > room) {
        int cut = room;
        while (cut > 0 && text[cut] != ' ')
            cut--;
        if (!cut)
            cut = room;
        print_clipped(row, (cols - cut) / 2, (cols - cut) / 2 + cut, text, colour);
        text += cut;
        while (*text == ' ')
            text++;
        n = length(text);
        row++;
    }
    print(row, n < cols ? (cols - n) / 2 : 0, text, colour);
}

static void copy(char *to, const char *from, int size)
{
    int i = 0;
    for (; i < size - 1 && from[i]; i++)
        to[i] = from[i];
    to[i] = 0;
}

static int same(const char *a, const char *b)
{
    while (*a && *a == *b)
        a++, b++;
    return *a == *b;
}

static int begins(const uint8_t *text, const char *with)
{
    while (*with)
        if (*text++ != (uint8_t)*with++)
            return 0;
    return 1;
}

/* writes a small number, returns the position of its terminating zero */
static char *number(char *to, unsigned value)
{
    char digits[12];
    int n = 0;
    do {
        unsigned tens = value / 10;
        digits[n++] = (char)('0' + value - 10 * tens);
        value = tens;
    } while (value);
    while (n)
        *to++ = digits[--n];
    *to = 0;
    return to;
}

static void clear_rows(int first, int last)
{
    for (int row = first; row <= last; row++)
        for (int col = 0; col < COLS; col++)
            put(row, col, ' ');
}

/* in the scroller: how to see what the keys do */
#define KEYS_PROMPT "Space/Pad X: Keys"

/* ---- the scroller -------------------------------------------------------- */

static void scroll_text(const char *text, int most, int effect)
{
    for (; *text && most && message_length < BANNER_MOST; text++, most--) {
        message_text[message_length] = (uint8_t)(*text & 0x7f);
        message_effect[message_length++] = (uint8_t)effect;
    }
}

static void scroll_say(const char *text, int effect)
{
    scroll_text(text, BANNER_MOST, effect);
}

static void scroll_gap(void)
{
    scroll_say("   ", FX_WAVE);
    scroll_say("\x7f \x7f \x7f", FX_BOUNCE); /* the font's ball: three, hopping */
    scroll_say("   ", FX_WAVE);
}

static void top_add(const char *text, int effect)
{
    for (; *text && top_length < TOP_MOST; text++) {
        top_text[top_length] = (uint8_t)(*text & 0x7f);
        top_effect[top_length++] = (uint8_t)effect;
    }
}

/* the screens with the two scrollers: the list, the settings and their pages,
 * and the list of keys */
/* The top scroller: where the list is, or which of the settings */
static void draw_top(const menu_t *menu)
{
    int inside = menu->state == STATE_SETTINGS || menu->state == STATE_PAGE ||
                 menu->state == STATE_KEYS;
    if (!inside && menu->state != STATE_LIST && top_length) {
        top_visible = 1;        /* waiting for something: as it was */
        return;
    }
    top_length = 0;
    if (demo && !inside) {
        top_add("Demo Mode", FX_TITLE);
        top_add("   ", FX_PATH);
        top_add("\x7f \x7f \x7f", FX_BOUNCE);
        top_add("   ", FX_PATH);
        top_add("Press a button for the main menu", FX_PATH);
        top_add("   ", FX_PATH);
        top_add("\x7f \x7f \x7f", FX_BOUNCE);
        top_add("   ", FX_PATH);
        top_visible = 1;
        return;
    }
    top_add(menu->state == STATE_KEYS ? "Key Mappings" : inside ? "Settings"
            : menu->depth ? menu->path[1].title : "Main Menu", FX_TITLE);
    top_add("   ", FX_PATH);
    int more = 0;
    if (menu->state == STATE_PAGE) {
        top_add(menu->page_title, FX_PATH);
        more = 1;
    } else if (!inside) {
        for (int d = 2; d <= menu->depth; d++, more = 1) {
            if (d > 2)
                top_add(" - ", FX_PATH);
            top_add(menu->path[d].title, FX_PATH);
        }
        if (menu->filter != FILTER_ALL) {
            top_add(menu->filter == FILTER_INSTALLED ? " [Installed]"
                    : " [Not installed]", FX_PATH);
            more = 1;
        }
    }
    if (more)
        top_add("   ", FX_PATH);
    top_add("\x7f", FX_BOUNCE);
    top_add("   ", FX_PATH);
    top_visible = 1;
}

static uint32_t top_random(void)        /* shifts only: no multiplier here */
{
    if (!top_seed)
        top_seed = (hal_random() ^ now) | 1;
    top_seed ^= top_seed << 13;
    top_seed ^= top_seed >> 17;
    top_seed ^= top_seed << 5;
    return top_seed;
}

/* A frame at a time. Every few seconds a new speed to make for: slow, middling
 * or fast, either way, or now and then a rest. It has momentum: the push
 * towards that speed builds up and dies away, so it gathers pace and slows in
 * curves, runs a little past, and a turn is seen coming. */
static void move_top(void)
{
    uint32_t passed = now - top_moved;
    top_moved = now;
    if (!top_visible || !top_length)
        return;
    for (uint32_t i = passed > 8 ? 8 : passed; i; i--) {
        if ((int32_t)(now - top_until) >= 0) {
            uint32_t r = top_random();
            if (top_aim && !(r & 7)) {
                top_aim = 0;
                top_until = now + 60 + (r >> 3 & 63);
            } else {
                if (r & 8)
                    top_way = -top_way;
                int pace = r >> 4 & 3;          /* in pixels a frame: */
                int32_t speed = pace == 0 ? 4096 + (int32_t)(r >> 8 & 1023)     /* 1 to 1.25 */
                    : pace == 3 ? 7168 + (int32_t)(r >> 8 & 1023)               /* 1.75 to 2 */
                    : 5120 + (int32_t)(r >> 8 & 2047);                          /* 1.25 to 1.75 */
                top_aim = top_way < 0 ? -speed : speed;
                top_until = now + 100 + (r >> 20 & 255);
            }
        }
        top_push += (((top_aim - top_speed) >> 5) - top_push) >> 4;
        top_speed += top_push;
    }
}

/* The bottom four rows: one message going past, with what the status bar
 * and the music's line say elsewhere. It starts again from the beginning when
 * the track changes or something is wrong; other news changes it where it is. */
static void draw_banner(const menu_t *menu)
{
    const char *wrong = !menu->answering ? "SYSTEM NOT ANSWERING"
        : menu->offline ? "NO SERVER: SHOWING WHAT IS ON THE CARD" : 0;
    /* no card, no music: what was last playing is not news */
    const char *music = menu->state == STATE_WAITING ? "" : menu->music.line;
    message_length = 0;
    scroll_say("        ", FX_WAVE);
    if (wrong) {
        scroll_say(wrong, FX_TALL);
        scroll_gap();
    }
    if (*music) {
        int label = 0;                  /* "Playing:" and the like, then what */
        while (music[label] && music[label] != ':')
            label++;
        if (music[label])
            label++;
        scroll_text(music, label, FX_BOUNCE);
        scroll_say(music + label, FX_TALL);
        scroll_gap();
    }
    if (menu->answering) {
        if (!menu->status_known)
            scroll_say("SYSTEM READY", FX_WAVE);
        else if (!(menu->status_flags & LP_STATUS_NETWORK))
            scroll_say("NO NETWORK", FX_WAVE);
        else {
            scroll_say(menu->ip[0] ? menu->ip : "NO ADDRESS", FX_WAVE);
            if (menu->network[0]) {
                scroll_say("   WIFI ", FX_WAVE);
                scroll_say(menu->network, FX_WAVE);
            }
        }
        scroll_gap();
        if (menu->status_known &&
            menu->status_flags & (LP_STATUS_SERVER | LP_STATUS_NOSERVER)) {
            scroll_say(menu->status_flags & LP_STATUS_SERVER ? "SERVER OK"
                       : "NO SERVER", FX_RIPPLE);
            scroll_gap();
        }
    }
    scroll_say(KEYS_PROMPT, FX_FLIP);
    scroll_gap();

    int about = (*music ? menu->music.current + 2 : 0) * 4 +
                (!menu->answering ? 1 : menu->offline ? 2 : 0);
    uint32_t again = banner_wanted & BANNER_AGAIN;
    if (about != message_about) {
        message_about = about;
        again ^= BANNER_AGAIN;
    }
    banner_wanted = BANNER_ON(rows - BANNER_ROWS, message_length) | again;
    draw_top(menu);
}

/* A screen begun: blank between the two scrollers, which every screen has */
static void frame(const menu_t *menu)
{
    clear_rows(0, ROWS - 1);
    draw_banner(menu);
}

static void message(menu_t *menu, int state, const char *first, const char *second,
                    const char *hint)
{
    menu->state = state;
    set_bar(-1);
    frame(menu);
    centre(middle(14), first, 0);
    centre(middle(17), second, ACCENT);
    centre(rows - 6, hint, ACCENT);      /* above the bottom scroller */
}

static void disk_failed(menu_t *menu)
{
    message(menu, STATE_ERROR, "COULD NOT USE THE SD CARD",
            "THE MENU COULD NOT READ ITS FILE", "PRESS FIRE TO TRY AGAIN");
}

/* ---- the list ------------------------------------------------------------ */

static void draw_position(const menu_t *menu)
{
    char text[32], *at = number(text, (unsigned)menu->selected + 1);
    *at++ = '/';
    number(at, (unsigned)menu->count);
    for (int col = cols - 12; col < cols - 2; col++)
        put(rows - 5, col, ' ');
    print_right(rows - 5, cols - 2, text, 0);
}

/* the columns a name has, from column 4 */
static int name_end(const entry_t *e)
{
    return e->tag == 'F' ? cols - 22 : cols - 18;
}

static void draw_name(const menu_t *menu, int at, int from)
{
    const entry_t *e = &menu->entry[at];
    int line = LIST_TOP + at - menu->top, end = name_end(e);
    for (int col = 4; col < end; col++)
        put(line, col, ' ');
    print_clipped(line, 4, end, e->name + from,
                  e->tag == 'U' || e->tag == 'S' ? ACCENT : 0);
}

/* a name too wide for its place starts again at the left, and waits */
static void still(menu_t *menu)
{
    menu->scrolled = 0;
    menu->scroll_at = now + SCROLL_AFTER;
}

static void scroll_name(menu_t *menu)
{
    if (!menu->count || (int32_t)(now - menu->scroll_at) < 0)
        return;
    const entry_t *e = &menu->entry[menu->selected];
    int over = length(e->name) - (name_end(e) - 4);
    if (over <= 0)
        return;
    if (menu->scrolled < over) {
        menu->scrolled++;
        menu->scroll_at = now +
            (menu->scrolled == over ? SCROLL_AFTER : SCROLL_EVERY);
    } else
        still(menu);
    draw_name(menu, menu->selected, menu->scrolled);
}

static void draw_rows(menu_t *menu)
{
    clear_rows(LIST_TOP - 1, LIST_TOP + list_rows());
    if (menu->count == 0 || (menu->count == 1 && menu->entry[0].tag == 'U'))
        centre(LIST_TOP + 2,
               menu->filter == FILTER_INSTALLED ? "NOTHING INSTALLED HERE"
               : menu->filter == FILTER_NOT_INSTALLED ? "ALL INSTALLED HERE"
               : "NOTHING HERE", ACCENT);
    for (int row = 0; row < list_rows() && menu->top + row < menu->count; row++) {
        const entry_t *e = &menu->entry[menu->top + row];
        int line = LIST_TOP + row;
        draw_name(menu, menu->top + row, 0);
        if (e->tag == 'F' && !same(e->type, "core")) {
            /* what it is, then where it comes from */
            print_clipped(line, cols - 20, cols - 12,
                          e->disks ? "2 DISKS" : e->type, ACCENT);
            if (e->where & LP_ON_CARD)
                print_right(line, cols - 3, "ON CARD", ACCENT);
            else
                print_right(line, cols - 3, "NETWORK", 0);
        } else if (e->tag == 'D' || e->tag == 'S') {
            if (menu->depth == 0 && e->games) {
                char text[32], *at = number(text, e->games);
                copy(at, " ON CARD", 10);
                print_right(line, cols - 6, text, ACCENT);
            }
            put(line, cols - 4, '>' | ACCENT);
        }
    }
    if (menu->top > 0)
        centre(LIST_TOP - 1, "^ ^ ^", ACCENT);
    if (menu->top + list_rows() < menu->count)
        centre(LIST_TOP + list_rows(), "V V V", ACCENT);
    still(menu);
}

static void draw_list(menu_t *menu)
{
    menu->state = STATE_LIST;
    /* the cursor on the screen, whatever its height now is */
    if (menu->selected < menu->top)
        menu->top = menu->selected;
    if (menu->selected >= menu->top + list_rows())
        menu->top = menu->selected - list_rows() + 1;
    if (menu->top > 0 && menu->top + list_rows() > menu->count)
        menu->top = menu->count > list_rows() ? menu->count - list_rows() : 0;
    frame(menu);
    draw_rows(menu);
    draw_position(menu);
    set_bar(menu->count ? LIST_TOP + menu->selected - menu->top : -1);
}

static void move_to(menu_t *menu, int to)
{
    int top = menu->top;
    if (!menu->count)
        return;
    if (menu->scrolled)                 /* put the name being left back */
        draw_name(menu, menu->selected, 0);
    menu->selected = to;
    if (to < top)
        top = to;
    if (to >= top + list_rows())
        top = to - list_rows() + 1;
    if (top != menu->top) {
        menu->top = top;
        draw_rows(menu);
    }
    still(menu);
    slide_bar(LIST_TOP + to - menu->top);
    draw_position(menu);
}

/* ---- two disk games ------------------------------------------------------ */

/* The systems whose launcher mounts both disks (system/firmware/src/menu.c). */
static int pairs_disks(const char *system)
{
    return same(system, "Amiga 500") || same(system, "Atari ST") ||
           same(system, "Apple II") || same(system, "Mac");
}

/* 1 or 2 for a name ending "...disk1"/"...disk2" or "_a"/"_b", by the same
 * rule as the Pico's; 0 otherwise. */
static int disk_number(const char *name)
{
    int n = length(name);
    if (n >= 5) {
        const char *tail = name + n - 5;
        if ((tail[0] | 32) == 'd' && (tail[1] | 32) == 'i' &&
            (tail[2] | 32) == 's' && (tail[3] | 32) == 'k' &&
            (tail[4] == '1' || tail[4] == '2'))
            return tail[4] - '0';
    }
    if (n >= 3 && name[n - 2] == '_') {
        char last = name[n - 1] | 32;
        if (last == 'a' || last == 'b')
            return last - 'a' + 1;
    }
    return 0;
}

/* whether "second" is the other disk of "first": the same but for 1->2, a->b */
static int follows(const char *first, const char *second)
{
    int n = length(first);
    if (length(second) != n)
        return 0;
    for (int i = 0; i < n - 1; i++)
        if (first[i] != second[i])
            return 0;
    return second[n - 1] == first[n - 1] + 1;
}

/* Lists each two disk game once, as its first disk without the disk's number.
 * The Pico fetches and mounts the second one. Returns the new count. */
static int join_disks(entry_t *list, int count)
{
    for (int i = 0; i < count; i++) {
        entry_t *a = &list[i];
        if (a->tag != 'F' || disk_number(a->name) != 1)
            continue;
        for (int j = 0; j < count; j++) {
            entry_t *b = &list[j];
            if (b->tag != 'F' || !same(a->type, b->type) || !follows(a->name, b->name))
                continue;
            uint8_t other = b->where;
            for (int k = j; k < count - 1; k++)
                list[k] = list[k + 1];
            count--;
            if (j < i)
                a = &list[--i];
            a->disks = 2;
            /* on the card only if both are */
            a->where = (uint8_t)((a->where & other & LP_ON_CARD) |
                                 ((a->where | other) & LP_ON_SERVER));
            int n = length(a->name);
            n -= a->name[n - 2] == '_' ? 2 : 5;
            while (n > 0 && (a->name[n - 1] == ' ' || a->name[n - 1] == '-' ||
                             a->name[n - 1] == '_' || a->name[n - 1] == '('))
                n--;
            if (n > 0)
                a->name[n] = 0;
            break;
        }
    }
    return count;
}

/* ---- talking to the Pico ------------------------------------------------- */

static void writing_screen(menu_t *menu)
{
    char text[40], *at;
    message(menu, STATE_WRITING, "UPDATING THE SYSTEM",
            "DO NOT SWITCH OFF", "");
    at = number(text, menu->piece * (LP_PIECE_BYTES / 1024u));
    copy(at, " KB OF ", 8);
    at = number(at + 7, (menu->size + 1023) >> 10);
    copy(at, " KB", 4);
    centre(middle(20), text, 0);
}

static void fetching(menu_t *menu, const char *what)
{
    if (menu->quiet)
        return;
    if (menu->asked == LP_PIECE) {
        writing_screen(menu);
    } else if (menu->asked == LP_LAUNCH) {
        message(menu, STATE_LOADING, "LOADING", what,
                "PRESS B OR ESC TO RETURN TO THE LIST");
        centre(middle(15), menu->entry[menu->selected].name, 0);
    } else
        message(menu, STATE_FETCHING, "ONE MOMENT", what, "");
}

/* sends a request: LP_LIST or LP_LAUNCH, an entry of the current listing or
 * LP_NO_INDEX and a path */
static int send_request(menu_t *menu, uint8_t type, uint16_t index,
                        const char *path)
{
    uint8_t *b = menu->buffer;
    for (int i = 0; i < SECTOR; i++)
        b[i] = 0;
    copy((char *)b, LP_REQUEST_MAGIC, 5);
    menu->sequence = menu->sequence == 255 ? 1 : menu->sequence + 1;
    b[4] = menu->sequence;
    b[5] = type;
    b[6] = (uint8_t)index;
    b[7] = (uint8_t)(index >> 8);
    b[LP_NEED_AT] = type == LP_PAGE ? menu->page : menu->need;
    b[LP_ACTION_AT] = type == LP_PAGE ? menu->action : 0;
    if (type == LP_PAGE) {
        for (int i = 0; i < LP_BOARD_BYTES; i++)
            b[LP_BOARD_AT + i] = menu->board[i];
        for (int i = 0; i < 4; i++)
            b[LP_SPARE_AT + i] = (uint8_t)(menu->spare >> 8 * i);
    }
    b[LP_PIECE_AT] = (uint8_t)menu->piece;
    b[LP_PIECE_AT + 1] = (uint8_t)(menu->piece >> 8);
    copy((char *)b + LP_PATH_AT, path, LP_PATH_SIZE);
    menu->asked = type;
    menu->heard = 0;
    menu->asked_at = now;
    menu->looked_at = now - LOOK_EVERY;         /* look at the first chance */
    menu->said[0] = 0;
    menu->again = 0;                    /* any answer awaited is not wanted */
    if (hal_disk_write(LP_REQUEST_SECTOR, b)) {
        disk_failed(menu);
        return 1;
    }
    return 0;
}

static void ask(menu_t *menu, uint8_t type, uint16_t index, const char *path)
{
    if (send_request(menu, type, index, path))
        return;
    menu->quiet = type == LP_LIST || type == LP_PAGE;
    menu->quiet_since = now;
    if (menu->quiet)
        menu->state = STATE_FETCHING;
    else
        fetching(menu, "WORKING...");
}

/* a name and, for a file, its extension apart */
static void listed_entry(entry_t *e, const char *name, int file)
{
    if (name[0] == '!')                 /* pinned to the top by the Pico */
        name++;
    int n = length(name), dot = -1;
    if (file)
        for (int i = n - 1; i > 0 && i >= n - 5; i--)
            if (name[i] == '.') { dot = i; break; }
    e->type[0] = 0;
    if (dot > 0 && dot < n - 1)
        copy(e->type, name + dot + 1, sizeof e->type);
    else
        dot = n;
    copy(e->name, name, dot + 1 < NAME_SIZE ? dot + 1 : NAME_SIZE);
}

static void choose(menu_t *menu);
static int save_settings(menu_t *menu);

/* Whether the filter lets an entry through. "Installed" is "on the card". */
static int wanted(const menu_t *menu, const entry_t *e)
{
    int installed = menu->filter == FILTER_INSTALLED;
    if (menu->filter == FILTER_ALL)
        return 1;
    if (!menu->depth)           /* systems: the Pico counts each one's games */
        return !installed || e->games;
    if (e->tag == 'D')          /* a system's first folder lists every game on
                                   the card, from whichever folder: its own
                                   folders add nothing to "installed" */
        return !installed || menu->depth > 1;
    if (same(e->type, "core"))  /* nothing to fetch */
        return installed;
    return installed == !!(e->where & LP_ON_CARD);
}

/* reads what the Pico last wrote for the status bar; 1 if it is news */
static int read_status(menu_t *menu)
{
    const uint8_t *b = menu->buffer;
    menu->status_at = now;
    if (hal_disk_read(LP_STATUS_SECTOR, menu->buffer))
        return 0;
    uint8_t known = (uint8_t)begins(b, LP_STATUS_MAGIC);
    menu->offer = known ? b[LP_STATUS_UPDATE] : LP_OFFER_NONE;
    uint8_t flags = known ? b[4] : 0;
    char address[LP_ADDRESS_SIZE], network[LP_NETWORK_SIZE];
    address[0] = network[0] = 0;
    if (known) {
        copy(address, (const char *)b + LP_STATUS_ADDRESS, sizeof address);
        copy(network, (const char *)b + LP_STATUS_NAME, sizeof network);
    }
    if (known == menu->status_known && flags == menu->status_flags &&
        same(address, menu->ip) && same(network, menu->network))
        return 0;
    menu->status_known = known;
    menu->status_flags = flags;
    copy(menu->ip, address, sizeof menu->ip);
    copy(menu->network, network, sizeof menu->network);
    return 1;
}

static void show_listing(menu_t *menu, int total, int flags)
{
    entry_t *list = menu->entry;
    int count = 0, back = menu->depth > 0;
    if (total > LP_MAX_ENTRIES)
        total = LP_MAX_ENTRIES;
    menu->total = (uint8_t)total;
    menu->listing_flags = (uint8_t)flags;
    if (back) {
        list[0].tag = 'U';
        list[0].disks = list[0].where = 0;
        list[0].type[0] = 0;
        copy(list[0].name, "< BACK", NAME_SIZE);
    }
    for (int i = 0; i < total; i++) {
        int in_sector = i % (SECTOR / LP_ENTRY_SIZE);
        if (!in_sector &&
            hal_disk_read(LP_ENTRY_SECTOR + i / (SECTOR / LP_ENTRY_SIZE), menu->buffer)) {
            disk_failed(menu);
            return;
        }
        uint8_t *from = menu->buffer + LP_ENTRY_SIZE * in_sector;
        from[LP_ENTRY_SIZE - 1] = 0;
        entry_t *e = &list[back + count++];
        e->index = (uint8_t)i;
        e->tag = from[0] & LP_DIR ? 'D' : 'F';
        e->where = from[0] & (LP_ON_CARD | LP_ON_SERVER);
        e->games = (uint16_t)(from[2] | from[3] << 8);
        e->disks = 0;
        listed_entry(e, (const char *)from + 4, e->tag == 'F');
    }
    if (menu->depth && pairs_disks(menu->path[1].title))
        count = join_disks(list + back, count);
    for (int i = 0; i < count; i++)     /* readable names */
        for (char *c = list[back + i].name; *c; c++)
            if (*c == '_')
                *c = ' ';

    int kept = 0;
    for (int i = 0; i < count; i++)
        if (wanted(menu, &list[back + i]))
            list[back + kept++] = list[back + i];
    count = kept;

    if (!menu->depth) {                 /* the settings, after the systems */
        entry_t *e = &list[count++];
        e->index = 0;
        e->tag = 'S';
        e->where = e->disks = 0;
        e->games = 0;
        e->type[0] = 0;
        copy(e->name, "<SETTINGS>", NAME_SIZE);
    }

    menu->count = back + count;
    menu->offline = (flags & LP_FLAG_OFFLINE) != 0;
    menu->selected = back && count ? 1 : 0;
    menu->top = 0;
    if (menu->restore && menu->path[menu->depth].selected < menu->count) {
        menu->selected = menu->path[menu->depth].selected;
        menu->top = menu->path[menu->depth].top;
    }
    menu->restore = 0;
    read_status(menu);          /* drawn with the list */
    int resume = menu->resume;
    menu->resume = 0;
    if ((resume == 1 && !menu->depth) || (resume == 2 && menu->depth == 1)) {
        const char *wanted = resume == 1 ? menu->last_system : menu->last_game;
        for (int i = 0; i < count; i++)
            if (list[i].tag != 'U' && same(list[i].name, wanted)) {
                menu->selected = i;
                if (resume == 1 && list[i].tag == 'D') {
                    menu->resume = 2;
                    choose(menu);
                    return;
                }
                break;
            }
    }
    draw_list(menu);
}

/* The next of all, installed and not installed: the listing is still on the
 * disk, so it is read again rather than asked for. The cursor stays on its
 * entry if that is still shown. */
static void next_filter(menu_t *menu)
{
    char name[NAME_SIZE];
    name[0] = 0;
    if (menu->count)
        copy(name, menu->entry[menu->selected].name, NAME_SIZE);
    menu->filter = menu->filter + 1 < FILTER_COUNT
                   ? (uint8_t)(menu->filter + 1) : FILTER_ALL;
    save_settings(menu);
    for (int i = 0; i < menu->depth; i++)       /* those places have moved */
        menu->path[i].selected = MAX_ENTRIES;
    menu->restore = menu->resume = 0;
    show_listing(menu, menu->total, menu->listing_flags);
    if (menu->state != STATE_LIST)
        return;
    for (int i = 0; i < menu->count; i++)
        if (same(menu->entry[i].name, name)) {
            move_to(menu, i);
            break;
        }
}

/* ---- files in the board's flash ------------------------------------------ */


static uint32_t read32(const uint8_t *b)
{
    return b[0] | (uint32_t)b[1] << 8 | (uint32_t)b[2] << 16 | (uint32_t)b[3] << 24;
}

static void flash_trouble(menu_t *menu, const char *why)
{
    message(menu, STATE_ERROR, "THAT DID NOT WORK", why, "PRESS FIRE TO GO BACK");
}

/* The launch wants a file in the flash: carry on if it is there already, and
 * otherwise ask whether to write it. */
static void wanted_in_flash(menu_t *menu, const uint8_t *b, const char *name)
{
    uint32_t address = read32(b + LP_NEEDS_AT);
    uint32_t size = read32(b + LP_NEEDS_AT + 4);
    uint32_t crc = read32(b + LP_NEEDS_AT + 8);
    char file[LP_MESSAGE_SIZE], text[48], *at;
    copy(file, name, sizeof file);

    /* whole blocks, clear of the core the board starts with */
    if (address < LP_FLASH_FIRST || address >= LP_FLASH_END ||
        (address & (LP_FLASH_BLOCK - 1)) || !size || size > LP_FLASH_LARGEST ||
        size > LP_FLASH_END - address) {
        flash_trouble(menu, "THIS UPDATE CANNOT BE STORED");
        return;
    }
    menu->address = address;
    menu->size = size;
    menu->crc = crc;
    message(menu, STATE_LOADING, "CHECKING THE SYSTEM", file, "");
    show();
    if (hal_flash_crc(address, size) == crc) {
        menu->need++;
        ask(menu, LP_LAUNCH, menu->game, "");
        return;
    }
    /* writing erases whole blocks: nothing past the file may be lost */
    uint32_t over = size & (LP_FLASH_BLOCK - 1);
    if (over && !hal_flash_blank(address + size, LP_FLASH_BLOCK - over)) {
        flash_trouble(menu, "STORING IT WOULD ERASE OTHER DATA");
        return;
    }
    int blank = hal_flash_blank(address, size);

    message(menu, STATE_CONFIRM, "", "", "B OR ESC: DO NOT WRITE");
    centre(middle(11), "THIS SYSTEM NEEDS A FILE STORED FIRST", 0);
    centre(middle(14), file, ACCENT);
    at = number(text, (size + 1023) >> 10);
    copy(at, " KB", 4);
    centre(middle(15), text, ACCENT);
    centre(middle(18), blank ? "NOTHING ELSE WILL BE CHANGED"
                     : "THAT PART HOLDS OTHER DATA, WHICH WILL BE REPLACED", 0);
    centre(middle(21), "HOLD FIRE OR ENTER FOR TWO SECONDS TO WRITE IT", 0);
    menu->armed = 0;
    menu->holding = 0;
}

/* the question: only fire, held down from fresh, writes */
static void confirm(menu_t *menu, uint8_t buttons, uint8_t pressed)
{
    if (pressed & BUTTON_BACK) {
        draw_list(menu);
        return;
    }
    if (!(buttons & BUTTON_SELECT)) {
        if (menu->holding)
            clear_rows(middle(23), middle(23));
        menu->armed = 1;
        menu->holding = 0;
    } else if (menu->armed && !menu->holding) {
        menu->holding = 1;
        menu->held_from = now;
        centre(middle(23), "KEEP HOLDING...", ACCENT);
    } else if (menu->holding && now - menu->held_from >= HOLD_TO_WRITE) {
        menu->piece = 0;
        ask(menu, LP_PIECE, menu->game, "");
    }
}

/* a part of the file has arrived: erase where a block begins, and program */
static void write_piece(menu_t *menu, uint32_t bytes)
{
    uint32_t offset = (uint32_t)menu->piece * LP_PIECE_BYTES;
    uint32_t left = menu->size - offset;
    if (bytes != (left < LP_PIECE_BYTES ? left : LP_PIECE_BYTES)) {
        flash_trouble(menu, "THE FILE ARRIVED THE WRONG SIZE");
        return;
    }
    for (uint32_t done = 0; done < bytes; done += SECTOR) {
        if (hal_disk_read(LP_PIECE_SECTOR + done / SECTOR, menu->buffer)) {
            disk_failed(menu);
            return;
        }
        uint32_t address = menu->address + offset + done;
        if (!(address & (LP_FLASH_BLOCK - 1)) && hal_flash_erase(address)) {
            flash_trouble(menu, "COULD NOT CLEAR THE STORAGE");
            return;
        }
        for (uint32_t page = 0; page < SECTOR && done + page < bytes; page += 256) {
            uint32_t count = bytes - done - page;
            if (hal_flash_program(address + page, menu->buffer + page,
                                  count < 256 ? (int)count : 256)) {
                flash_trouble(menu, "COULD NOT STORE THE FILE");
                return;
            }
        }
    }
    if (offset + bytes < menu->size) {
        menu->piece++;
        ask(menu, LP_PIECE, menu->game, "");
        return;
    }
    message(menu, STATE_LOADING, "CHECKING WHAT WAS WRITTEN", "", "");
    show();
    if (hal_flash_crc(menu->address, menu->size) != menu->crc) {
        flash_trouble(menu, "THE STORED COPY IS NOT RIGHT");
        return;
    }
    menu->need++;
    menu->piece = 0;
    ask(menu, LP_LAUNCH, menu->game, "");
}

/* in the hint's place, while a choice that writes is being held */
static void say_holding(void)
{
    clear_rows(rows - 5, rows - 5);
    centre(rows - 5, "KEEP HOLDING...", ACCENT);
}

static void show_page(menu_t *menu, int total, const char *title, int live);
static void page_changes(menu_t *menu);

/* looks for the Pico's answer to the last request */
static void listen(menu_t *menu)
{
    if (now - menu->looked_at < (menu->editing ? 1u : LOOK_EVERY))
        return;
    menu->looked_at = now;
    uint8_t *b = menu->buffer;
    if (hal_disk_read(LP_REPLY_SECTOR, b)) {
        disk_failed(menu);
        return;
    }
    if (!begins(b, LP_REPLY_MAGIC) || b[4] != menu->sequence) {
        if (!menu->heard && now - menu->asked_at > ANSWER_WITHIN)
            message(menu, STATE_ERROR, "THE SYSTEM DID NOT ANSWER",
                    "ITS SOFTWARE MAY NEED UPDATING",
                    "PRESS FIRE TO TRY AGAIN");
        return;
    }
    menu->heard = 1;
    uint8_t state = b[5];
    b[LP_MESSAGE_AT + LP_MESSAGE_SIZE - 1] = 0;
    const char *said = (const char *)b + LP_MESSAGE_AT;
    if (state == LP_LISTING) {
        copy(menu->path[menu->depth].folder, (const char *)b + LP_PATH_AT, LP_PATH_SIZE);
        show_listing(menu, b[6] | b[7] << 8, b[8]);
    } else if (state == LP_PAGE_READY && menu->asked == LP_PAGE) {
        char title[TITLE_SIZE];
        copy(title, said, sizeof title);
        show_page(menu, b[6] | b[7] << 8, title, (b[8] & LP_FLAG_LIVE) != 0);
    } else if (state == LP_FAILED) {
        char why[LP_MESSAGE_SIZE];
        copy(why, said, sizeof why);
        message(menu, STATE_ERROR, "THAT DID NOT WORK", why, "PRESS FIRE TO GO BACK");
    } else if (state == LP_NEEDS && menu->asked == LP_LAUNCH) {
        wanted_in_flash(menu, b, said);
    } else if (state == LP_PIECE_READY && menu->asked == LP_PIECE) {
        write_piece(menu, b[6] | (uint32_t)b[7] << 8);
    } else if (!same(menu->said, said)) {
        copy(menu->said, said, sizeof menu->said);
        menu->asked_at = now;
        fetching(menu, menu->said);
    } else if (now - menu->asked_at > GIVE_UP_AFTER) {
        message(menu, STATE_ERROR, "THE SYSTEM HAS STOPPED ANSWERING", menu->said,
                "PRESS FIRE TO GO BACK");
    }
}

/* ---- the menu in the board's flash ---------------------------------------
 *
 * This menu reads the start of the flash, where the board's own menu is, and
 * says what it holds. The Pico may then offer to put this one there; it does
 * the writing, with this core gone and the screen dark. */

static void put_word(uint8_t *to, uint32_t value)
{
    for (int i = 0; i < 4; i++)
        to[i] = (uint8_t)(value >> (8 * i));
}

/* a piece of the flash at a time, then the report */
static void identify(menu_t *menu)
{
    if (!MENU_BUILD || menu->ident_told)
        return;
    uint8_t *b = menu->buffer;
    if (!menu->ident_at) {              /* a report is coming */
        for (int i = 0; i < SECTOR; i++)
            b[i] = 0;
        copy((char *)b, LP_IDENT_READING, 5);
        if (hal_disk_write(LP_IDENT_SECTOR, b))
            return;                     /* again at the next look */
    }
    if (menu->ident_at < LP_MENU_BYTES) {
        uint32_t n = LP_MENU_BYTES - menu->ident_at;
        if (n > IDENT_PIECE)
            n = IDENT_PIECE;
        menu->ident_crc = hal_flash_crc_part(menu->ident_crc, menu->ident_at, n);
        menu->ident_at += n;
        if (menu->ident_at == LP_MENU_HEAD)
            menu->ident_head = menu->ident_crc;
        return;
    }
    for (int i = 0; i < SECTOR; i++)
        b[i] = 0;
    copy((char *)b, LP_IDENT_MAGIC, 5);
    put_word(b + LP_IDENT_BUILD, MENU_BUILD);
    put_word(b + LP_IDENT_CRC, menu->ident_crc);
    put_word(b + LP_IDENT_HEAD, menu->ident_head);
    if (!hal_disk_write(LP_IDENT_SECTOR, b))
        menu->ident_told = 1;
}

/* an answer to an offer: a request that gets no reply, so what is being waited
 * for stands */
static void tell_update(menu_t *menu, uint8_t action)
{
    uint8_t *b = menu->buffer;
    for (int i = 0; i < SECTOR; i++)
        b[i] = 0;
    copy((char *)b, LP_REQUEST_MAGIC, 5);
    menu->sequence = menu->sequence == 255 ? 1 : menu->sequence + 1;
    b[4] = menu->sequence;
    b[5] = LP_UPDATE;
    b[6] = (uint8_t)LP_NO_INDEX;
    b[7] = (uint8_t)(LP_NO_INDEX >> 8);
    b[LP_ACTION_AT] = action;
    show();             /* the notice is up before the system hears it is */
    if (hal_disk_write(LP_REQUEST_SECTOR, b))
        disk_failed(menu);
}

static void update_notice(menu_t *menu)
{
    message(menu, STATE_UPDATE_NOTICE, "UPDATING THE BUILT-IN MENU",
            "DO NOT SWITCH OFF", "");
    centre(middle(20), "THE SCREEN WILL GO DARK FOR A FEW MINUTES.", 0);
    centre(middle(21), "THE MENU THEN COMES BACK BY ITSELF.", 0);
    menu->notice_at = now;
}

static void update_question(menu_t *menu)
{
    message(menu, STATE_UPDATE_ASK, "UPDATE THE BUILT-IN MENU?",
            "FROM THE MENU ON THE SD CARD", "HOLD FIRE: UPDATE   B/ESC: NOT NOW");
    centre(middle(20), "THE SCREEN WILL GO DARK FOR A FEW MINUTES.", 0);
    centre(middle(21), "DO NOT SWITCH OFF UNTIL THE MENU IS BACK.", 0);
    menu->armed = menu->holding = 0;
}

/* what the Pico's offer, as last read, asks of the screen */
static void follow_offer(menu_t *menu)
{
    if (menu->offer == LP_OFFER_NONE) {
        menu->answered = 0;
        if (menu->state == STATE_UPDATE_ASK || menu->state == STATE_UPDATE_NOTICE)
            draw_list(menu);
    } else if (menu->state == STATE_LIST && !menu->answered) {
        if (menu->offer == LP_OFFER_ASK) {
            update_question(menu);
        } else if (menu->offer == LP_OFFER_NOTICE) {
            menu->answered = 1;
            update_notice(menu);
            tell_update(menu, LP_UPDATE_SHOWN);
        }
    }
}

/* the question: only fire pressed afresh and held says yes */
static void update_asked(menu_t *menu, uint8_t buttons, uint8_t pressed)
{
    if (pressed & BUTTON_BACK) {
        menu->answered = 1;
        draw_list(menu);
        tell_update(menu, LP_UPDATE_NO);
        return;
    }
    if (!(buttons & BUTTON_SELECT)) {
        if (menu->holding)
            clear_rows(middle(23), middle(23));
        menu->armed = 1;
        menu->holding = 0;
    } else if (menu->armed && !menu->holding) {
        menu->holding = 1;
        menu->held_from = now;
        centre(middle(23), "KEEP HOLDING...", ACCENT);
    } else if (menu->holding && now - menu->held_from >= HOLD_TO_WRITE) {
        menu->answered = 1;
        update_notice(menu);
        tell_update(menu, LP_UPDATE_YES);
    }
}

/* the list of systems, from the beginning */
static void start_again(menu_t *menu)
{
    menu->depth = 0;
    menu->path[0].folder[0] = 0;
    menu->offline = 0;
    menu->restore = 0;
    menu->count = 0;
    menu->need = 0;
    menu->piece = 0;
    ask(menu, LP_LIST, LP_NO_INDEX, "");
}

/* ---- the settings -------------------------------------------------------- */

/* They are kept in a sector of the loader's file. */
static void load_settings(menu_t *menu)
{
    const uint8_t *b = menu->buffer;
    menu->screen_choice = SIZE_AUTO;
    menu->forget = 0;
    menu->filter = FILTER_ALL;
    menu->update_mode = 0;
    menu->last_system[0] = menu->last_game[0] = 0;
    if (!hal_disk_read(LP_SETTINGS_SECTOR, menu->buffer) &&
        begins(b, LP_SETTINGS_MAGIC)) {
        if (b[LP_SETTINGS_SCREEN] < SIZE_COUNT)
            menu->screen_choice = b[LP_SETTINGS_SCREEN];
        menu->forget = b[LP_SETTINGS_FORGET] == 1;
        if (b[LP_SETTINGS_FILTER] < FILTER_COUNT)
            menu->filter = b[LP_SETTINGS_FILTER];
        if (b[LP_SETTINGS_UPDATE] <= LP_MODE_OFF)
            menu->update_mode = b[LP_SETTINGS_UPDATE];
        else
            menu->update_mode = LP_MODE_OFF;
        if (!menu->forget) {
            copy(menu->last_system, (const char *)b + LP_SETTINGS_SYSTEM, NAME_SIZE);
            copy(menu->last_game, (const char *)b + LP_SETTINGS_GAME, NAME_SIZE);
        }
    }
    fit(menu);
}

static int save_settings(menu_t *menu)
{
    uint8_t *b = menu->buffer;
    for (int i = 0; i < SECTOR; i++)
        b[i] = 0;
    copy((char *)b, LP_SETTINGS_MAGIC, 5);
    b[LP_SETTINGS_SCREEN] = menu->screen_choice;
    b[LP_SETTINGS_FORGET] = menu->forget;
    b[LP_SETTINGS_FILTER] = menu->filter;
    b[LP_SETTINGS_UPDATE] = menu->update_mode;
    copy((char *)b + LP_SETTINGS_SYSTEM, menu->last_system, LP_SETTINGS_NAME);
    copy((char *)b + LP_SETTINGS_GAME, menu->last_game, LP_SETTINGS_NAME);
    return hal_disk_write(LP_SETTINGS_SECTOR, b);
}

/* The game about to start, for the next time the loader does. Failing to note
 * it is no reason not to start the game. */
static void remember(menu_t *menu)
{
    const char *system = menu->depth ? menu->path[1].title : "";
    const char *game = menu->entry[menu->selected].name;
    if (menu->forget ||
        (same(system, menu->last_system) && same(game, menu->last_game)))
        return;
    copy(menu->last_system, system, NAME_SIZE);
    copy(menu->last_game, game, NAME_SIZE);
    save_settings(menu);
}

/* the settings' rows: back, three kept here, then the Pico's pages */
#define SETTING_BACK    0
#define SETTING_SCREEN  1
#define SETTING_PLACE   2
#define SETTING_UPDATE  3       /* of the built-in menu */
#define SETTING_PAGES   4       /* the first of them */
#define SETTING_COUNT   10

static int setting_line(int setting)
{
    return setting < SETTING_PAGES ? 4 + setting : 5 + setting;
}

static void value(int row, const char *text)
{
    print(row, 24, "<", ACCENT);
    print(row, 26, text, 0);
    print(row, 27 + length(text), ">", ACCENT);
}

/* Names and values start at the left, so that they can still be read and put
 * right if a size too large for the screen has been chosen. */
static void draw_settings(menu_t *menu)
{
    static const char *const pages[SETTING_COUNT - SETTING_PAGES] = {
        "NETWORK", "BLUETOOTH", "LAST START", "RELOAD THE MENU", "BOOTSEL",
        "ABOUT" };
    menu->state = STATE_SETTINGS;
    frame(menu);
    print(setting_line(SETTING_BACK), 4, "< BACK", ACCENT);
    print(setting_line(SETTING_SCREEN), 4, "SCREEN SIZE", 0);
    value(setting_line(SETTING_SCREEN), sizes[menu->screen_choice].name);
    print(setting_line(SETTING_PLACE), 4, "REMEMBER MY PLACE", 0);
    value(setting_line(SETTING_PLACE), menu->forget ? "OFF" : "ON");
    static const char *const modes[] = { "AUTOMATIC", "ASK FIRST", "OFF" };
    print(setting_line(SETTING_UPDATE), 4, "MENU UPDATE", 0);
    value(setting_line(SETTING_UPDATE),
          modes[(menu->update_mode ? menu->update_mode : LP_MODE_UNSET)
                - LP_MODE_AUTO]);
    for (int i = SETTING_PAGES; i < SETTING_COUNT; i++) {
        print(setting_line(i), 4, pages[i - SETTING_PAGES], 0);
        print(setting_line(i), 24, ">", ACCENT);
    }
    print(rows - 5, 2, "LEFT/RIGHT CHANGE   B/ESC BACK", ACCENT);
    set_bar(setting_line(menu->setting));
}

static void open_settings(menu_t *menu)
{
    ask_screen(menu);
    fit(menu);
    menu->setting = SETTING_SCREEN;
    draw_settings(menu);
}

/* asks the Pico for a page, having it do "action" first */
static void open_page(menu_t *menu, uint8_t page, uint8_t action)
{
    menu->page = page;
    menu->action = action;
    ask(menu, LP_PAGE, LP_NO_INDEX, "");
}

static void settings(menu_t *menu, uint8_t pressed)
{
    int at = menu->setting, step = 0;
    if (pressed & (BUTTON_UP | BUTTON_DOWN)) {
        if (pressed & BUTTON_UP)
            at = at ? at - 1 : SETTING_COUNT - 1;
        else
            at = at < SETTING_COUNT - 1 ? at + 1 : 0;
        menu->setting = (uint8_t)at;
        slide_bar(setting_line(at));
    } else if ((pressed & BUTTON_BACK) ||
               ((pressed & BUTTON_SELECT) && at == SETTING_BACK)) {
        draw_list(menu);
    } else if (at >= SETTING_PAGES) {
        if (pressed & (BUTTON_SELECT | BUTTON_RIGHT)) {
            menu->cursor = 0;
            menu->page_top = 0;
            menu->lines = 0;
            menu->has_entry = menu->editing = menu->queued = 0;
            /* the pages, in the order of their rows */
            static const uint8_t page_of[SETTING_COUNT - SETTING_PAGES] = {
                LP_PAGE_BOARD, LP_PAGE_BLUETOOTH, LP_PAGE_LOG, LP_PAGE_RELOAD,
                LP_PAGE_FIRMWARE, LP_PAGE_ABOUT };
            open_page(menu, page_of[at - SETTING_PAGES], 0);
        }
    } else if (at != SETTING_BACK) {
        if (pressed & (BUTTON_RIGHT | BUTTON_SELECT))
            step = 1;
        else if (pressed & BUTTON_LEFT)
            step = -1;
        if (!step)
            return;
        if (at == SETTING_SCREEN) {
            step += menu->screen_choice;
            if (step < 0)
                step = SIZE_COUNT - 1;
            if (step >= SIZE_COUNT)
                step = 0;
            menu->screen_choice = (uint8_t)step;
            fit(menu);
        } else if (at == SETTING_UPDATE) {
            int mode = menu->update_mode ? menu->update_mode : LP_MODE_UNSET;
            mode += step;
            if (mode < LP_MODE_AUTO)
                mode = LP_MODE_OFF;
            if (mode > LP_MODE_OFF)
                mode = LP_MODE_AUTO;
            menu->update_mode = (uint8_t)mode;
        } else {
            menu->forget = !menu->forget;
            menu->last_system[0] = menu->last_game[0] = 0;
        }
        if (save_settings(menu))
            disk_failed(menu);
        else
            draw_settings(menu);
    }
}

/* ---- a page of the settings, written by the Pico ------------------------- */

#define PAGE_TOP        6       /* its first line; "back" is on row 4 */

static int page_rows(void)
{
    return rows - PAGE_TOP - 6;
}

static int actions(const menu_t *menu)
{
    int n = 0;
    for (int i = 0; i < menu->lines; i++)
        n += menu->line[i].kind != LP_LINE_TEXT;
    return n;
}

/* the line of the "cursor"th action, from 1 */
static int action_line(const menu_t *menu, int cursor)
{
    for (int i = 0; i < menu->lines; i++)
        if (menu->line[i].kind != LP_LINE_TEXT && !--cursor)
            return i;
    return -1;
}

/* ---- the on-screen keyboard ---------------------------------------------- */

/* For a page with a line being typed. Every character is on show: the cursor
 * goes about them and fire types the one it is on, so nothing is typed that was
 * not chosen. Under them are shift, space, delete one, empty the line, and the
 * page's own choices. A real keyboard just types: the system software takes
 * what it types while the line is asked for, and Enter there connects. */
#define KB_LETTERS  5           /* rows of characters */
#define KB_TOOLS    KB_LETTERS  /* the row of shift ... clear */
#define KB_CHOICES  (KB_TOOLS + 1)      /* the row of the page's choices */
#define KB_WIDE     48          /* three columns a character, sixteen of them */
#define KB_DELETE   2           /* its place among the tools */

static const char *const kb_letters[2][2] = {
    { "abcdefghijklm", "nopqrstuvwxyz" }, { "ABCDEFGHIJKLM", "NOPQRSTUVWXYZ" } };
static const char *const kb_others[3] = {
    "0123456789", "!\"#$%&'()*+,-./:", ";<=>?@[\\]^_`{|}~" };
static const char *const kb_tool[4] = { "SHIFT", "SPACE", "DELETE", "CLEAR" };

static const char *kb_characters(const menu_t *menu, int row)
{
    return row < 2 ? kb_letters[menu->shifted][row] : kb_others[row - 2];
}

static int entry_line(const menu_t *menu)
{
    for (int i = 0; i < menu->lines; i++)
        if (menu->line[i].kind == LP_LINE_ENTRY)
            return i;
    return -1;
}

/* the "n"th of the page's choices, from 0; NULL when there is none */
static const char *kb_choice(const menu_t *menu, int n, uint8_t *action)
{
    for (int i = 0; i < menu->lines; i++)
        if (menu->line[i].kind == LP_LINE_ACTION && !n--) {
            if (action)
                *action = menu->line[i].action;
            return menu->line[i].text;
        }
    return 0;
}

static int kb_keys(const menu_t *menu, int row)
{
    if (row < KB_LETTERS)
        return length(kb_characters(menu, row));
    if (row == KB_TOOLS)
        return 4;
    int n = 0;
    while (kb_choice(menu, n, 0))
        n++;
    return n;
}

/* where a key's left bracket goes, from the keyboard's left edge, and its width */
static int kb_place(const menu_t *menu, int row, int key, int *wide)
{
    if (row < KB_LETTERS) {
        *wide = 3;
        return key + key + key;
    }
    int at = 0;
    for (int i = 0;; i++) {
        const char *label = row == KB_TOOLS ? kb_tool[i] : kb_choice(menu, i, 0);
        *wide = length(label) + 2;
        if (i == key)
            return at;
        at += *wide + 1;
    }
}

/* up or down: to the key nearest below or above */
static void kb_change_row(menu_t *menu, int step)
{
    int wide, from = kb_place(menu, menu->key_row, menu->key_col, &wide);
    from += from + wide;                /* twice the middle */
    int row = menu->key_row, n;
    do {
        row += step;
        if (row < 0)
            row = KB_CHOICES;
        if (row > KB_CHOICES)
            row = 0;
    } while (!(n = kb_keys(menu, row)));
    int best = 0, off = 10000;
    for (int i = 0; i < n; i++) {
        int at = kb_place(menu, row, i, &wide);
        at += at + wide - from;
        if (at < 0)
            at = -at;
        if (at < off) {
            off = at;
            best = i;
        }
    }
    menu->key_row = (uint8_t)row;
    menu->key_col = (uint8_t)best;
}

/* the first row of the keyboard page, and a character row's place below it */
static int kb_top(void)
{
    return 4 + (rows - 24) / 2;
}

static void draw_keyboard(menu_t *menu, int slide)
{
    int top = kb_top(), left = (cols - KB_WIDE) / 2, entry = entry_line(menu);
    clear_rows(3, rows - 6);
    draw_banner(menu);
    /* a line ending in ':' just before the one typed names it, and is shown
     * above it; else it is the password, named beside it */
    const char *name = entry ? menu->line[entry - 1].text : "";
    int named = *name && name[length(name) - 1] == ':';
    int left_of = left + (named ? 1 : 11);
    /* what is above the line: the network; below it: what went wrong */
    for (int i = 0, above = top, below = top + 3; i < menu->lines; i++)
        if (menu->line[i].kind == LP_LINE_TEXT && !(named && i == entry - 1))
            print_clipped(i < entry ? above++ : below++, left + 1, cols - 1,
                          menu->line[i].text, i < entry ? 0 : ACCENT);
    const char *typed = menu->line[entry].text;
    int n = length(typed), room = cols - 1 - left_of;
    if (n > room) {             /* the end of it, where the typing is */
        typed += n - room;
        n = room;
    }
    print(top + 2 - named, left + 1, named ? name : "PASSWORD:", ACCENT);
    print_clipped(top + 2, left_of, cols - 1, typed, 0);
    put(top + 2, left_of + n, '_' | ACCENT);
    if (n && n < 22) {
        /* (the software sends only the end of a long one: no count then) */
        char count[] = "00 TYPED";
        int tens = 0, units = n;
        while (units >= 10) {
            units -= 10;
            tens++;
        }
        count[0] = (char)(tens ? '0' + tens : ' ');
        count[1] = (char)('0' + units);
        print(top + 2, left + 39, count, ACCENT);
    }
    if (menu->key_row == KB_CHOICES && menu->key_col >= kb_keys(menu, KB_CHOICES))
        menu->key_row = menu->key_col = 0;      /* the choice has gone */
    int bar_at = 0;
    for (int row = 0; row <= KB_CHOICES; row++) {
        int line = top + 5 + row + (row >= KB_TOOLS) + (row >= KB_CHOICES);
        int keys = kb_keys(menu, row);
        for (int key = 0; key < keys; key++) {
            int wide, at = left + kb_place(menu, row, key, &wide);
            int here = row == menu->key_row && key == menu->key_col;
            put(line, at, here ? '[' | ACCENT : ' ');
            if (row < KB_LETTERS)
                put(line, at + 1, (uint8_t)kb_characters(menu, row)[key]);
            else
                print_clipped(line, at + 1, cols - 1, row == KB_TOOLS
                              ? kb_tool[key] : kb_choice(menu, key, 0), 0);
            if (at + wide - 1 < cols)
                put(line, at + wide - 1, here ? ']' | ACCENT : ' ');
        }
        if (row == menu->key_row)
            bar_at = line;
    }
    if (slide)
        slide_bar(bar_at);
    else
        set_bar(bar_at);
}

/* which action, from 1, line "at" is */
static int action_of_line(const menu_t *menu, int at)
{
    int n = 0;
    for (int i = 0; i <= at; i++)
        n += menu->line[i].kind != LP_LINE_TEXT;
    return n;
}

/* after the page's lines are read: typing begins when such a line appears */
static void look_for_entry(menu_t *menu)
{
    int at = entry_line(menu);
    if (at >= 0 && !menu->has_entry) {
        menu->cursor = (uint8_t)action_of_line(menu, at);
        menu->editing = 1;
        menu->shifted = menu->key_row = menu->key_col = 0;
        menu->clearing = menu->queued = 0;
    }
    if (at < 0) {
        if (menu->editing) {            /* the keyboard goes, the page is back */
            clear_rows(3, rows - 6);
            print(4, 4, "< BACK", ACCENT);
        }
        menu->editing = menu->clearing = 0;
    }
    menu->has_entry = at >= 0;
}

static void queue_key(menu_t *menu, uint8_t action)
{
    if (menu->queued < KEY_QUEUE)
        menu->queue[menu->queued++] = action;
}

static void queue_character(menu_t *menu, char c)
{
    queue_key(menu, (uint8_t)(LP_KEY_CHARACTER + c - 32));
}

/* is there anything to delete: shown, waiting to go, or on its way */
static int something_typed(const menu_t *menu)
{
    int at = entry_line(menu);
    return (at >= 0 && menu->line[at].text[0]) || menu->queued ||
           (menu->again && menu->action);
}

static void draw_page(menu_t *menu, int slide)
{
    if (menu->editing) {
        draw_keyboard(menu, slide);
        return;
    }
    int at = menu->cursor ? action_line(menu, menu->cursor) : -1;
    if (at >= 0 && at < menu->page_top)
        menu->page_top = (uint8_t)at;
    if (at >= 0 && at >= menu->page_top + page_rows())
        menu->page_top = (uint8_t)(at - page_rows() + 1);
    clear_rows(PAGE_TOP - 1, rows - 6);
    draw_banner(menu);
    for (int row = 0; row < page_rows() && menu->page_top + row < menu->lines; row++) {
        int i = menu->page_top + row;
        print_clipped(PAGE_TOP + row, 4, cols - 2, menu->line[i].text,
                      menu->line[i].kind == LP_LINE_TEXT ? 0 : ACCENT);
    }
    if (menu->page_top > 0)
        centre(PAGE_TOP - 1, "^ ^ ^", ACCENT);
    if (menu->page_top + page_rows() < menu->lines)
        centre(PAGE_TOP + page_rows(), "V V V", ACCENT);
    int row = at < 0 ? 4 : PAGE_TOP + at - menu->page_top;
    if (slide)
        slide_bar(row);
    else
        set_bar(row);
}

/* reads the Pico's lines; 1 if any differs from what is held, -1 on a disk
 * error */
static int read_page(menu_t *menu, int total)
{
    int changed = total != menu->lines;
    for (int i = 0; i < total; i++) {
        int in_sector = i % (SECTOR / LP_ENTRY_SIZE);
        if (!in_sector &&
            hal_disk_read(LP_PIECE_SECTOR + i / (SECTOR / LP_ENTRY_SIZE), menu->buffer)) {
            disk_failed(menu);
            return -1;
        }
        uint8_t *from = menu->buffer + LP_ENTRY_SIZE * in_sector;
        from[LP_ENTRY_SIZE - 1] = 0;
        char text[sizeof menu->line[0].text];
        copy(text, (const char *)from + 4, sizeof text);
        if (menu->line[i].kind != from[0] || menu->line[i].action != from[1] ||
            !same(menu->line[i].text, text))
            changed = 1;
        menu->line[i].kind = from[0];
        menu->line[i].action = from[1];
        copy(menu->line[i].text, text, sizeof menu->line[i].text);
    }
    menu->lines = (uint8_t)total;
    return changed;
}

static void page_hint(const menu_t *menu)
{
    clear_rows(rows - 5, rows - 5);
    if (menu->editing) {
        print(rows - 5, 2, cols >= 76
              ? "FIRE TYPE  B/DEL DELETE, HOLD: ALL  SELECT SHIFT  START OK"
              : "FIRE TYPE  B DELETE, HOLD: ALL  START OK", ACCENT);
        return;
    }
    print(rows - 5, 2, actions(menu) ? "FIRE CHOOSE   B/ESC BACK"
                                     : "UP/DOWN READ   B/ESC BACK", ACCENT);
}

static void show_page(menu_t *menu, int total, const char *title, int live)
{
    if (total > LP_PAGE_LINES)
        total = LP_PAGE_LINES;
    if (read_page(menu, total) < 0)
        return;
    if (menu->cursor > actions(menu))
        menu->cursor = 0;
    menu->state = STATE_PAGE;
    copy(menu->page_title, title, TITLE_SIZE);
    menu->holding = 0;
    menu->armed = 0;
    menu->live = (uint8_t)live;
    menu->page_at = now;
    look_for_entry(menu);
    frame(menu);
    print(4, 4, "< BACK", ACCENT);
    page_hint(menu);
    draw_page(menu, 0);
}

/* the answer to asking for a live page again: the cursor stays on the choice
 * it was on, and nothing is redrawn if nothing changed */
static void page_changes(menu_t *menu)
{
    if (now - menu->looked_at < LOOK_EVERY)
        return;
    menu->looked_at = now;
    uint8_t *b = menu->buffer;
    if (hal_disk_read(LP_REPLY_SECTOR, b)) {
        disk_failed(menu);
        return;
    }
    if (!begins(b, LP_REPLY_MAGIC) || b[4] != menu->sequence ||
        b[5] != LP_PAGE_READY) {
        if (now - menu->asked_at > ANSWER_WITHIN) {
            menu->again = 0;
            menu->page_at = now;
        }
        return;
    }
    menu->again = 0;
    menu->page_at = now;
    menu->live = (b[8] & LP_FLAG_LIVE) != 0;
    int total = b[6] | b[7] << 8;
    if (total > LP_PAGE_LINES)
        total = LP_PAGE_LINES;
    int at = menu->cursor ? action_line(menu, menu->cursor) : -1;
    int chosen = at >= 0 ? menu->line[at].action : -1;
    if (read_page(menu, total) <= 0)
        return;
    if (chosen >= 0) {
        int n = 0, found = 0;
        for (int i = 0; i < menu->lines && !found; i++)
            if (menu->line[i].kind != LP_LINE_TEXT) {
                n++;
                found = menu->line[i].action == chosen;
            }
        menu->cursor = (uint8_t)(found ? n : 0);
    }
    if (menu->cursor > actions(menu))
        menu->cursor = 0;
    look_for_entry(menu);
    if (chosen >= 0 && !menu->cursor) {
        menu->holding = 0;              /* what was being held is gone */
        menu->armed = 0;
    }
    page_hint(menu);
    draw_page(menu, 0);
    if (menu->holding)
        say_holding();
}

static void page(menu_t *menu, uint8_t buttons, uint8_t pressed)
{
    int count = actions(menu), at = menu->cursor ? action_line(menu, menu->cursor) : -1;
    if (!(buttons & BUTTON_SELECT)) {
        menu->armed = 1;                /* fire has been let go here */
        if (menu->holding) {
            menu->holding = 0;
            page_hint(menu);
        }
    }
    if (menu->editing) {
        if (pressed)
            menu->clearing = 0;
        if (pressed & (BUTTON_UP | BUTTON_DOWN)) {
            kb_change_row(menu, pressed & BUTTON_UP ? -1 : 1);
            draw_page(menu, 1);
            return;
        }
        if (pressed & (BUTTON_LEFT | BUTTON_RIGHT)) {
            int keys = kb_keys(menu, menu->key_row), key = menu->key_col;
            if (pressed & BUTTON_LEFT)
                key = key ? key - 1 : keys - 1;
            else
                key = key + 1 < keys ? key + 1 : 0;
            menu->key_col = (uint8_t)key;
        } else if (pressed & BUTTON_SELECT) {
            uint8_t action = 0;
            if (menu->key_row < KB_LETTERS)
                queue_character(menu, kb_characters(menu, menu->key_row)[menu->key_col]);
            else if (menu->key_row == KB_CHOICES) {
                if (kb_choice(menu, menu->key_col, &action))
                    queue_key(menu, action);    /* after the keys typed */
            } else if (menu->key_col == 0)
                menu->shifted ^= 1;
            else if (menu->key_col == 1)
                queue_character(menu, ' ');
            else if (menu->key_col == KB_DELETE)
                queue_key(menu, LP_KEY_ERASE);
            else
                menu->clearing = 1;
        } else if (pressed & BUTTON_CAPITALS) {
            menu->shifted ^= 1;
        } else if (pressed & BUTTON_NUMBERS) {
            uint8_t action = 0;                 /* the first choice: connect */
            if (kb_choice(menu, 0, &action))
                queue_key(menu, action);
        } else if (pressed & BUTTON_BACK) {
            if (something_typed(menu))
                queue_key(menu, LP_KEY_ERASE);
            else {
                menu->has_entry = menu->editing = menu->queued = 0;
                draw_settings(menu);
                return;
            }
        } else
            return;
        draw_page(menu, 0);
        return;
    }
    if ((pressed & BUTTON_BACK) || ((pressed & BUTTON_SELECT) && at < 0)) {
        menu->has_entry = menu->queued = 0;
        draw_settings(menu);
    } else if (pressed & (BUTTON_UP | BUTTON_DOWN)) {
        menu->holding = 0;
        if (count) {
            if (pressed & BUTTON_UP)
                menu->cursor = (uint8_t)(menu->cursor ? menu->cursor - 1 : count);
            else
                menu->cursor = (uint8_t)(menu->cursor < count ? menu->cursor + 1 : 0);
        } else if ((pressed & BUTTON_UP) && menu->page_top > 0) {
            menu->page_top--;
        } else if ((pressed & BUTTON_DOWN) &&
                   menu->page_top + page_rows() < menu->lines) {
            menu->page_top++;
        }
        draw_page(menu, 1);
    } else if (at >= 0 && menu->line[at].kind == LP_LINE_ACTION) {
        if (pressed & BUTTON_SELECT)
            open_page(menu, menu->page, menu->line[at].action);
    } else if (at >= 0 && (buttons & BUTTON_SELECT)) {
        if (menu->armed && !menu->holding) {
            menu->holding = 1;
            menu->held_from = now;
            say_holding();
        } else if (menu->holding && now - menu->held_from >= HOLD_TO_WRITE) {
            menu->holding = 0;
            open_page(menu, menu->page, menu->line[at].action);
        }
    }
}

/* ---- the list of keys ---------------------------------------------------- */

/* Every binding, one a line: what it does, the keyboard's key, the pad's
 * button. A line without a key is a heading. The widths fit 50 columns: 18,
 * 13 and 12. (The menu's are in step() and page(), the music's in
 * music_buttons() and rtl/hid_loader.v, the rest in the system program's hid.c
 * and menu.c.) 32 lines: all of them are on a full screen at once. */
static const struct { const char *what, *key, *pad; } key_list[] = {
    { "MOVING, CHOOSING", 0, 0 },
    { "UP AND DOWN", "UP, DOWN", "D-PAD" },
    { "A PAGE AT A TIME", "LEFT, RIGHT", "D-PAD L/R" },
    { "OPEN OR START", "ENTER", "A" },
    { "BACK", "ESC, BKSPACE", "B" },
    { "FILTER THE LIST", "F2", "SELECT" },
    { "MUSIC IN THE MENU", 0, 0 },
    { "PREVIOUS TRACK", "F3", "L SHOULDER" },
    { "NEXT TRACK", "F4", "R SHOULDER" },
    { "PAUSE OR PLAY", "F6", "START" },
    { "MUSIC ON OR OFF", "F5", "-" },
    { "VISUALS: SHOW, SWAP", "V", "L2, R2" },
    { "SETTINGS", 0, 0 },
    { "CHANGE A VALUE", "LEFT, RIGHT", "D-PAD L/R" },
    { "CONFIRM: HOLD 2 S", "HOLD ENTER", "HOLD A" },
    { "TYPING", 0, 0 },
    { "TYPE", "ANY KEY", "A ON A KEY" },
    { "DELETE ONE", "BKSPACE, DEL", "B" },
    { "EMPTY IT ALL", "HOLD DEL", "HOLD B" },
    { "CAPITALS", "SHIFT", "SELECT" },
    { "FINISH", "ENTER", "START" },
    { "LEAVE, WHEN EMPTY", "ESC", "B" },
    { "SYSTEM MENU", 0, 0 },
    { "OPEN OR CLOSE", "F11 OR F12", "-" },
    { "TROUBLESHOOTING", "SHIFT+F11", "-" },
    { "MOVE IN IT", "UP, DOWN", "D-PAD" },
    { "A PAGE AT A TIME", "PGUP, PGDN", "-" },
    { "CHOOSE", "ENTER, SPACE", "A" },
    { "BACK", "ESC", "B OR LEFT" },
    { "WHILE A GAME RUNS", 0, 0 },
    { "THE CORE'S MENU", "F12", "-" },
    { "SYSTEM MENU", "F11", "-" },
    { "F11 FOR THE GAME", "ALT+F11", "-" },
    { "BACK TO THIS MENU", "VIA F11 MENU", "HOLD SEL 5 S" },
};
#define KEY_LINES ((int)(sizeof key_list / sizeof key_list[0]))

/* from the second row of the screen to the music's line */
static int key_rows(void)
{
    return rows - 8;
}

static void draw_keys(menu_t *menu)
{
    int room = key_rows();
    int what = cols >= 76 ? 4 : 3, key = cols >= 76 ? 32 : cols >= 64 ? 28 : 22;
    int pad = cols >= 76 ? 52 : cols >= 64 ? 46 : 36;
    menu->state = STATE_KEYS;
    set_bar(-1);
    clear_rows(0, ROWS - 1);
    draw_banner(menu);
    for (int row = 0; row < room && menu->keys_top + row < KEY_LINES; row++) {
        int i = menu->keys_top + row, line = 3 + row;
        if (!key_list[i].key) {
            print(line, 2, key_list[i].what, ACCENT);
            if (!row) {
                print(line, key, "KEYBOARD", ACCENT);
                print(line, pad, "PAD", ACCENT);
            }
            continue;
        }
        print(line, what, key_list[i].what, 0);
        print(line, key, key_list[i].key, 0);
        print(line, pad, key_list[i].pad, 0);
    }
    draw_banner(menu);
    print(rows - 5, 2, room >= KEY_LINES ? "SPACE, X, B OR ESC: CLOSE"
          : menu->keys_top + room < KEY_LINES
          ? "DOWN: MORE   SPACE, X, B, ESC: CLOSE"
          : "UP: BACK     SPACE, X, B, ESC: CLOSE", ACCENT);
}

static void open_keys(menu_t *menu)
{
    menu->keys_from = (uint8_t)menu->state;
    menu->keys_top = 0;
    menu->holding = menu->armed = 0;
    draw_keys(menu);
}

static void keys_shown(menu_t *menu, uint16_t pressed)
{
    int room = key_rows(), most = KEY_LINES > room ? KEY_LINES - room : 0;
    if (pressed & (BUTTON_KEYS | BUTTON_BACK)) {
        if (menu->keys_from == STATE_SETTINGS) {
            draw_settings(menu);
        } else if (menu->keys_from == STATE_PAGE) {
            menu->state = STATE_PAGE;
            frame(menu);
            print(4, 4, "< BACK", ACCENT);
            page_hint(menu);
            draw_page(menu, 0);
        } else
            draw_list(menu);
    } else if ((pressed & BUTTON_DOWN) && menu->keys_top < most) {
        menu->keys_top++;
        draw_keys(menu);
    } else if ((pressed & BUTTON_UP) && menu->keys_top) {
        menu->keys_top--;
        draw_keys(menu);
    }
}

/* Drive A has a file: speak to the Pico, but only if it is the loader's own.
 * The Pico may have mounted anything there, and writing to a game would damage
 * it. */
static void open_disk(menu_t *menu)
{
    if (hal_disk_read(0, menu->buffer)) {
        disk_failed(menu);
        return;
    }
    if (!begins(menu->buffer, LP_FILE_MAGIC)) {
        message(menu, STATE_ERROR, "THE MENU'S FILE ON THE CARD IS WRONG",
                "SWITCH OFF AND ON AGAIN", "PRESS FIRE TO TRY AGAIN");
        menu->count = 0;
        menu->depth = 0;
        menu->asked = 0;
        return;
    }
    load_settings(menu);
    menu->resume = menu->last_system[0] != 0;
    menu->ident_told = 0;
    menu->offer = LP_OFFER_NONE;
    menu->answered = 0;
    start_again(menu);
}

/* ---- input --------------------------------------------------------------- */

static void go_back(menu_t *menu)
{
    if (menu->depth == 0)
        return;
    menu->depth--;
    menu->restore = 1;
    ask(menu, LP_LIST, LP_NO_INDEX, menu->path[menu->depth].folder);
}

static void choose(menu_t *menu)
{
    if (!menu->count)
        return;
    const entry_t *e = &menu->entry[menu->selected];
    if (e->tag == 'S') {
        open_settings(menu);
    } else if (e->tag == 'U') {
        go_back(menu);
    } else if (e->tag == 'D') {
        if (menu->depth + 1 >= MAX_DEPTH)
            return;
        menu->path[menu->depth].selected = menu->selected;
        menu->path[menu->depth].top = menu->top;
        menu->depth++;
        copy(menu->path[menu->depth].title, e->name, TITLE_SIZE);
        menu->restore = 0;
        ask(menu, LP_LIST, e->index, "");
    } else {
        menu->game = e->index;
        menu->need = 0;
        menu->piece = 0;
        remember(menu);
        ask(menu, LP_LAUNCH, e->index, "");
    }
}

static void waiting(menu_t *menu)
{
    menu->status_known = 0;             /* nothing to read it from */
    menu->status_at = now;
    menu->status_flags = 0;
    menu->ip[0] = menu->network[0] = 0;
    message(menu, STATE_WAITING, "WAITING FOR THE SD CARD", "", "F12 MENU");
    menu->started = now;
    menu->told_waiting = 0;
}

void menu_init(menu_t *menu, uint16_t held, uint32_t frames)
{
    now = frames;
    music_init(&menu->music);
    message_length = message_about = 0;
    banner_wanted = banner_shown = message_sum = 0;
    top_length = top_visible = 0;
    top_speed = top_aim = top_push = 0;
    top_sum = top_shown = top_seed = 0;
    top_moved = top_until = frames;
    top_speed_shown = 0;
    balls_on = 0;
    idle_since = faded_at = frames;
    visual_shown = 0;
    show_depth = waking = demo = 0;
    menu_show_kind = swapping = swap_back = 0;
    show_keys = 0;
    shown_since = frames;
    menu->held = held & (BUTTON_PREVIOUS - 1);
    menu->held_since = frames;
    menu->repeated_at = frames;
    menu->mounts = 0;
    menu->count = 0;
    menu->depth = 0;
    menu->offline = 0;
    menu->filter = FILTER_ALL;
    menu->total = menu->listing_flags = 0;
    menu->sequence = 0;
    menu->asked = 0;
    menu->need = 0;
    menu->piece = 0;
    menu->game = 0;
    menu->armed = menu->holding = 0;
    menu->screen_choice = SIZE_AUTO;
    menu->setting = 0;
    menu->ident_at = menu->ident_crc = menu->ident_head = 0;
    menu->ident_told = menu->update_mode = menu->offer = menu->answered = 0;
    menu->notice_at = 0;
    menu->forget = menu->resume = 0;
    menu->last_system[0] = menu->last_game[0] = 0;
    menu->page = menu->action = menu->lines = menu->cursor = menu->page_top = 0;
    menu->live = menu->again = 0;
    menu->quiet = 0;
    menu->scrolled = 0;
    menu->keys_from = menu->keys_top = 0;
    menu->page_title[0] = 0;
    menu->answering = 1;                /* until it has been silent a while */
    ask_screen(menu);
    fit(menu);
    hal_board_id(menu->board);
    waiting(menu);
    unknown = 1;
    show();
}

/* three dots, lit in turn, under whatever is being waited for */
static void dots(const menu_t *menu)
{
    int row = middle(menu->state == STATE_WRITING ||
                     menu->state == STATE_UPDATE_NOTICE ? 23 : 20);
    int lit = (int)(now >> 4 & 3);
    for (int i = 0; i < 3; i++)
        put(row, cols / 2 - 3 + 2 * i, i < lit ? '*' | ACCENT : '.' | ACCENT);
}

static void step(menu_t *menu, uint16_t buttons, uint32_t frames,
                 int mounted, unsigned mounts)
{
    uint16_t pressed = (uint16_t)(buttons & ~menu->held);
    uint16_t repeating = 0;
    now = frames;
    if (buttons != menu->held) {
        menu->held = buttons;
        menu->held_since = frames;
        menu->repeated_at = frames;
    } else if (frames - menu->held_since >= REPEAT_AFTER) {
        /* up and down repeat, the faster the longer; pages repeat slowly */
        uint16_t moving = buttons & (BUTTON_UP | BUTTON_DOWN);
        uint32_t every = frames - menu->held_since >= REPEAT_FAST
                         ? REPEAT_EVERY / 2 : REPEAT_EVERY;
        int on_keys = menu->state == STATE_PAGE && menu->editing;
        if (!moving && (menu->state == STATE_LIST || on_keys)) {
            moving = buttons & (BUTTON_LEFT | BUTTON_RIGHT);
            if (!on_keys)
                every = REPEAT_PAGE;
        }
        if (moving && frames - menu->repeated_at >= every) {
            pressed = repeating = moving;
            menu->repeated_at = frames;
        }
    }

    /* The status bar. The Pico looks at the loader's file all the time it has
     * nothing else to do, so its silence only means something then: not while
     * it is working on a request, nor before it has put the file there. */
    int idle = mounted && menu->asked &&
        (menu->state == STATE_LIST || menu->state == STATE_SETTINGS ||
         menu->state == STATE_PAGE || menu->state == STATE_CONFIRM ||
         menu->state == STATE_ERROR || menu->state == STATE_KEYS);
    uint8_t answering = hal_pico_quiet() < PICO_SILENT ? 1
                        : idle ? 0 : menu->answering;
    if (answering != menu->answering) {
        menu->answering = answering;
        menu->status_known = 0;         /* nothing from before is shown */
        menu->status_at = frames - STATUS_EVERY + STATUS_SOON;
        draw_banner(menu);
    }
    int looked = answering && mounted &&
        (menu->state == STATE_LIST || menu->state == STATE_SETTINGS ||
         menu->state == STATE_PAGE || menu->state == STATE_UPDATE_ASK ||
         menu->state == STATE_UPDATE_NOTICE || menu->state == STATE_KEYS) &&
        frames - menu->status_at >= STATUS_EVERY;
    if (looked && read_status(menu))
        draw_banner(menu);

    if (!mounted) {
        if (menu->state != STATE_WAITING)
            waiting(menu);
        else if (!menu->told_waiting && frames - menu->started > 600) {
            centre(middle(17), "CHECK THAT THE SD CARD IS IN", ACCENT);
            menu->told_waiting = 1;
        }
        return;
    }
    if (menu->state == STATE_WAITING || mounts != menu->mounts) {
        menu->mounts = mounts;
        open_disk(menu);
        return;
    }
    if (looked)
        follow_offer(menu);
    if (menu->state == STATE_LIST || menu->state == STATE_FETCHING ||
        menu->state == STATE_SETTINGS || menu->state == STATE_PAGE)
        identify(menu);

    /* the list of keys: from a list, the settings or a page not being typed on
     * (there the space belongs to what is typed) */
    if (menu->state == STATE_KEYS) {
        keys_shown(menu, pressed);
        return;
    }
    if ((pressed & BUTTON_KEYS) &&
        (menu->state == STATE_LIST || menu->state == STATE_SETTINGS ||
         (menu->state == STATE_PAGE && !menu->editing))) {
        open_keys(menu);
        return;
    }

    if (menu->state == STATE_FETCHING) {
        if (menu->quiet && frames - menu->quiet_since >= QUIET_FRAMES) {
            menu->quiet = 0;
            set_bar(-1);
            fetching(menu, menu->said[0] ? menu->said : "WORKING...");
        }
        listen(menu);
        if (menu->state == STATE_FETCHING && !menu->quiet)
            dots(menu);
    } else if (menu->state == STATE_PAGE) {
        if (!menu->again && menu->clearing && !menu->queued) {
            if (something_typed(menu))
                queue_key(menu, LP_KEY_ERASE);
            else
                menu->clearing = 0;
        }
        if (menu->again) {
            page_changes(menu);
        } else if (menu->queued ||
                   (menu->live && frames - menu->page_at >=
                    (menu->has_entry ? TYPING_AGAIN : PAGE_AGAIN))) {
            menu->action = 0;
            if (menu->queued) {
                menu->action = menu->queue[0];
                menu->queued--;
                for (int i = 0; i < menu->queued; i++)
                    menu->queue[i] = menu->queue[i + 1];
            }
            if (!send_request(menu, LP_PAGE, LP_NO_INDEX, ""))
                menu->again = 1;
        }
        if (menu->state == STATE_PAGE)
            page(menu, buttons, pressed);
    } else if (menu->state == STATE_ERROR) {
        if (!(pressed & (BUTTON_SELECT | BUTTON_BACK)))
            return;
        if (menu->asked == LP_PAGE)
            draw_settings(menu);
        else if (menu->asked != LP_LIST && menu->count)
            draw_list(menu);            /* the list is still here */
        else if (menu->depth)
            go_back(menu);
        else
            open_disk(menu);
    } else if (menu->state == STATE_SETTINGS) {
        settings(menu, pressed);
    } else if (menu->state == STATE_UPDATE_ASK) {
        update_asked(menu, buttons, pressed);
    } else if (menu->state == STATE_UPDATE_NOTICE) {
        /* nothing interrupts it; the Pico takes it down, or this core goes */
        if (frames - menu->notice_at >= NOTICE_FRAMES)
            draw_list(menu);
        else
            dots(menu);
    } else if (menu->state == STATE_CONFIRM) {
        confirm(menu, buttons, pressed);
    } else if (menu->state == STATE_WRITING) {
        listen(menu);                   /* nothing interrupts a write */
        if (menu->state == STATE_WRITING)
            dots(menu);
    } else if (menu->state == STATE_LOADING) {
        if (pressed & (BUTTON_SELECT | BUTTON_BACK))
            draw_list(menu);
        else {
            listen(menu);
            if (menu->state == STATE_LOADING)
                dots(menu);
        }
    } else {
        int last = menu->count - 1, at = menu->selected;
        if (!pressed)
            scroll_name(menu);
        /* a held button stops at the end; only a fresh press goes round */
        if (pressed & BUTTON_UP)
            move_to(menu, at ? at - 1 : repeating ? 0 : last);
        else if (pressed & BUTTON_DOWN)
            move_to(menu, at < last ? at + 1 : repeating ? last : 0);
        else if (pressed & BUTTON_LEFT)
            move_to(menu, at > list_rows() ? at - list_rows() : 0);
        else if (pressed & BUTTON_RIGHT)
            move_to(menu, at + list_rows() < last ? at + list_rows() : last);
        if (pressed & BUTTON_SELECT)
            choose(menu);
        else if (pressed & BUTTON_BACK)
            go_back(menu);
        else if (pressed & BUTTON_CAPITALS)     /* pad Select, or F2 */
            next_filter(menu);
    }
}

/* The music's controls among the buttons, and what is left for the menu. A
 * pad's shoulders and Start are the menu's switches too (capitals, numbers):
 * the music's while there is music to control. While something is typed,
 * Start is the keyboard's (connect) and the shoulders are the music's alone.
 * F3 to F6 are always the music's. */
static uint16_t music_buttons(menu_t *menu, uint16_t buttons, uint32_t frames)
{
    int typing = menu->state == STATE_PAGE && menu->editing;
    unsigned controls = 0;
    if (buttons & BUTTON_PREVIOUS)
        controls |= MUSIC_PREVIOUS;
    if (buttons & BUTTON_NEXT)
        controls |= MUSIC_NEXT;
    if ((buttons & BUTTON_PAUSE) && !(typing && (buttons & BUTTON_NUMBERS)))
        controls |= MUSIC_PAUSE;
    if (buttons & BUTTON_ONOFF)
        controls |= MUSIC_ONOFF;
    if (music_poll(&menu->music, controls, frames))
        draw_banner(menu);
    if (typing || music_on(&menu->music)) {
        if (buttons & BUTTON_PREVIOUS)
            buttons &= (uint16_t)~BUTTON_CAPITALS;
        if (buttons & (BUTTON_NEXT | (typing ? 0 : BUTTON_PAUSE)))
            buttons &= (uint16_t)~BUTTON_NUMBERS;
    }
    return buttons & (BUTTON_PREVIOUS - 1);
}

static void next_visual(void)
{
    do
        menu_show_kind = (uint8_t)((menu_show_kind + 1) % VISUAL_KINDS);
    while (!(VISUALS_BUILT >> menu_show_kind & 1));
}

static void previous_visual(void)
{
    do
        menu_show_kind = (uint8_t)((menu_show_kind + VISUAL_KINDS - 1) %
                                   VISUAL_KINDS);
    while (!(VISUALS_BUILT >> menu_show_kind & 1));
}

/* V or a trigger: the show at once, and while it is up, round to the next one,
 * or "back" to the one before */
static void show_asked(const menu_t *menu, uint32_t frames, int back)
{
    if (menu->state != STATE_LIST)
        return;
    if (demo && show_depth > 16) {
        swapping = 1;
        swap_back = back != 0;
    } else
        idle_since = frames - menu_idle_after;
}

/* the buttons the menu is to have, with the show seen to */
static uint16_t attend(const menu_t *menu, uint16_t buttons, uint32_t frames)
{
    if (buttons || menu->state != STATE_LIST) {
        idle_since = frames;
        if (buttons && show_depth)
            waking = 1;
    }
    if (!buttons)
        waking = 0;
    uint32_t passed = frames - faded_at;
    int idle = menu->state == STATE_LIST && frames - idle_since >= menu_idle_after;
    if (idle != demo) {
        demo = (uint8_t)idle;
        draw_top(menu);
    }
    if (idle) {
        if (passed >= 2) {              /* going: a second, out and in */
            faded_at = frames;
            if (swapping) {             /* dark, then the next one up */
                if (show_depth > 16) {
                    show_depth--;
                } else {
                    if (swap_back)
                        previous_visual();
                    else
                        next_visual();
                    swapping = swap_back = 0;
                }
            } else if (show_depth < 32) {
                show_depth++;
                shown_since = frames;
            } else if (frames - shown_since >= SHOW_FOR(menu_show_kind)) {
                swapping = 1;
            }
        }
    } else if (passed) {                /* back: an eighth of one */
        faded_at = frames;
        int was = show_depth;
        show_depth = show_depth > 4 ? show_depth - 4 : 0;
        swapping = swap_back = 0;
        if (was > 16 && show_depth <= 16)
            next_visual();              /* another one next time */
    }
    return waking ? 0 : buttons;
}

/* The plane of balls: while it shows, a picture is worked out (balls.c) each
 * time the core has taken up the last. Its loop starts when it comes up. */

static void move_balls(void)
{
    if (!(VISUALS_BUILT & 128) || show_depth <= 16 || menu_show_kind != 7) {
        balls_on = 0;
        return;
    }
    if (!balls_on) {
        balls_on = 1;
        balls_clock = 0;
    } else {
        if (now == balls_from || !hal_balls_taken())
            return;
        for (balls_clock += now - balls_from; balls_clock >= BALLS_LOOP;)
            balls_clock -= BALLS_LOOP;
    }
    balls_from = now;
    balls_at(balls_clock, ball_next, ball_colour);
    hal_balls(ball_next, ball_colour);
}

/* Deleting while typing: pad B, DELETE on the screen and a keyboard's Delete or
 * Backspace take one character away at the press; held long, any of them empties
 * the line. */
static void deleting(menu_t *menu, uint16_t buttons, uint32_t frames)
{
    int typing = menu->state == STATE_PAGE && menu->editing;
    int key = (buttons & BUTTON_DELETE) != 0;
    int on_screen = (buttons & BUTTON_SELECT) && menu->key_row == KB_TOOLS &&
                    menu->key_col == KB_DELETE;
    if (typing && key && !menu->delete_key) {
        menu->clearing = 0;
        queue_key(menu, LP_KEY_ERASE);
    }
    menu->delete_key = (uint8_t)key;
    if (!typing || !(key || on_screen || (buttons & BUTTON_BACK)))
        menu->delete_down = 0;
    else if (!menu->delete_down) {
        menu->delete_down = 1;
        menu->delete_since = frames;
    } else if (menu->delete_down == 1 && frames - menu->delete_since >= LONG_PRESS) {
        menu->delete_down = 2;
        menu->clearing = 1;
    }
}

void menu_poll(menu_t *menu, uint16_t buttons, uint32_t frames,
               int mounted, unsigned mounts)
{
    uint16_t show_now = buttons & (BUTTON_SHOW | BUTTON_SHOW_BACK);
    if (show_now & ~show_keys)
        show_asked(menu, frames, show_now & ~show_keys & BUTTON_SHOW_BACK);
    show_keys = show_now;
    deleting(menu, buttons, frames);
    /* Backspace is "back" as well: while typing it only deletes */
    if ((buttons & BUTTON_DELETE) && menu->state == STATE_PAGE && menu->editing)
        buttons &= (uint16_t)~BUTTON_BACK;
    buttons = music_buttons(menu, buttons, frames);     /* the music's go on */
    step(menu, attend(menu, buttons, frames), frames, mounted, mounts);
    move_top();
    show();
    move_balls();
}
