/* See music.h. No multiplication or division: the processor has neither. */
#include "music.h"

#define NEXT_SET        0x80000000u
#define NO_TRACK        MUSIC_MOST      /* PLAY of it stops */
#define STATUS_READING  0x10u           /* a table word is on its way */
#define STATUS_CHANGING 0x80u           /* the player has not yet left a track */

void music_init(music_t *m)
{
    for (unsigned i = 0; i < sizeof *m; i++)
        ((uint8_t *)m)[i] = 0;
    m->current = m->upcoming = m->last = m->named = -1;
}

int music_on(const music_t *m)
{
    return m->table && !m->off;
}

/* ---- the order ------------------------------------------------------------ */

static uint32_t draw(music_t *m)        /* xorshift */
{
    uint32_t r = m->random ? m->random : 0x9e3779b9u;
    r ^= r << 13;
    r ^= r >> 17;
    r ^= r << 5;
    return m->random = r;
}

static int has(const music_t *m, int i)
{
    return (int)(m->played[i >> 5] >> (i & 31) & 1);
}

static void new_round(music_t *m)
{
    for (int i = 0; i < MUSIC_MOST / 32; i++)
        m->played[i] = 0;
}

/* may be drawn: not played this round, and not the one just played */
static int open_to(const music_t *m, int i)
{
    return !has(m, i) && (m->count == 1 || i != m->last);
}

/* one of those the round still has; a new round when there is none */
static int shuffled(music_t *m)
{
    int open = 0;
    for (int i = 0; i < m->count; i++)
        open += open_to(m, i);
    if (!open) {
        new_round(m);
        for (int i = 0; i < m->count; i++)
            open += open_to(m, i);
    }
    if (!open)
        return -1;
    uint32_t mask = 1;
    while (mask < (uint32_t)open)
        mask = mask << 1 | 1;
    uint32_t pick;
    do
        pick = draw(m) & mask;
    while (pick >= (uint32_t)open);
    for (int i = 0; i < m->count; i++)
        if (open_to(m, i) && !pick--)
            return i;
    return -1;
}

/* what a step would play: -1 back through what has played, +1 forward again,
 * then something new */
static int peek(music_t *m, int step)
{
    if (!m->count)
        return -1;
    if (step < 0 && m->kept)
        return m->history[m->at ? m->at - 1 : 0];
    if (m->kept && m->at + 1 < m->kept)
        return m->history[m->at + 1];
    if (m->upcoming >= 0 && m->upcoming < m->count)
        return m->upcoming;
    return shuffled(m);
}

/* a step to "i" has been made */
static void take(music_t *m, int i, int step)
{
    if (step < 0 && m->kept) {
        if (m->at)
            m->at--;
        return;
    }
    if (m->kept && m->at + 1 < m->kept && m->history[m->at + 1] == i) {
        m->at++;
        return;
    }
    if (has(m, i))
        new_round(m);
    m->played[i >> 5] |= 1u << (i & 31);
    m->last = (int16_t)i;
    if (m->kept == MUSIC_HISTORY) {
        for (int k = 0; k + 1 < MUSIC_HISTORY; k++)
            m->history[k] = m->history[k + 1];
        m->kept--;
    }
    m->history[m->kept] = (uint16_t)i;
    m->at = m->kept++;
}

static void forget(music_t *m)
{
    new_round(m);
    m->kept = m->at = 0;
    m->current = m->upcoming = m->last = m->named = -1;
    m->next_written = m->failing = m->failures = 0;
}

/* ---- the player ----------------------------------------------------------- */

static void control(const music_t *m)
{
    hal_music_write(MR_CONTROL, (unsigned)!m->off | (unsigned)m->paused << 1 |
                                (unsigned)m->started << 2);
}

/* what follows the current track, told to the core so that it needs nobody */
static void plan(music_t *m)
{
    m->upcoming = (int16_t)peek(m, 1);
    if (m->upcoming < 0)
        return;
    hal_music_write(MR_NEXT, (uint32_t)m->upcoming);
    m->next_written = 1;
}

/* "step" on (or back), now */
static void play(music_t *m, int step)
{
    int i = peek(m, step);
    if (i < 0)
        return;
    take(m, i, step);
    m->current = (int16_t)i;
    m->upcoming = -1;
    m->next_written = 0;
    m->way = (int8_t)step;
    m->failing = 0;
    m->started = 1;
    control(m);
    hal_music_write(MR_PLAY, (uint32_t)i);
    plan(m);
}

static void stop(music_t *m)
{
    hal_music_write(MR_PLAY, NO_TRACK);
    m->current = -1;
    m->next_written = m->failing = 0;
}

/* ---- the line ------------------------------------------------------------- */

static void read_name(music_t *m, int i)
{
    if (m->named == i)
        return;
    m->name[0] = 0;
    for (int word = 0; word < (MUSIC_NAME >> 2); word++) {
        hal_music_write(MR_ADDRESS, ((uint32_t)i << 6) + (uint32_t)word);
        int waited = 0;
        while (hal_music_read(MR_STATUS) & STATUS_READING)
            if (++waited > 100000)
                return;
        uint32_t v = hal_music_read(MR_DATA);
        int end = 0;
        for (int k = 0; k < 4; k++) {
            uint8_t c = (uint8_t)(v >> (8 * k));
            /* the screen has capitals, digits and signs: other bytes as '?' */
            m->name[word * 4 + k] = (char)(!c ? 0 : c < 32 || c > 126 ? '?' : c);
            end |= !c;
        }
        if (end)
            break;
    }
    m->name[MUSIC_NAME - 1] = 0;
    m->named = (int16_t)i;
}

static char *append(char *to, const char *end, const char *text)
{
    while (*text && to < end)
        *to++ = *text++;
    *to = 0;
    return to;
}

static int length(const char *s)
{
    int n = 0;
    while (s[n])
        n++;
    return n;
}

/* the line as it should read now; 1 if that is news */
static int say(music_t *m, const char *first, int track, const char *why)
{
    char line[MUSIC_LINE];
    /* a failure is read on a screen's 76 columns too */
    char *end = line + (why ? 76 : MUSIC_LINE - 4);
    line[0] = 0;
    char *to = append(line, end, first);
    if (track >= 0) {
        read_name(m, track);
        /* a failure's reason is not to be pushed off the screen */
        /* "Title (System) - Artist" reads as "... composed by Artist" */
        const char *artist = 0;
        for (const char *p = m->name; *p; p++)
            if (p[0] == ' ' && p[1] == '-' && p[2] == ' ')
                artist = p + 3;
        char *stop = why ? end - 3 - length(why) : end;
        for (const char *p = m->name; *p && to < stop; p++) {
            if (artist && p == artist - 3) {
                to = append(to, stop, " composed by ");
                p = artist;
                if (to == stop)
                    break;
            }
            *to++ = *p;
            *to = 0;
        }
        if (why) {
            to = append(to, end, " - ");
            append(to, end, why);
        }
    }
    int same = 1;
    for (int i = 0; i < MUSIC_LINE; i++) {
        if (line[i] != m->line[i])
            same = 0;
        if (!line[i])
            break;
    }
    if (same)
        return 0;
    append(m->line, m->line + MUSIC_LINE - 1, line);
    return 1;
}

static const char *reason(unsigned why)
{
    static const char *const text[] = { "unknown", "not a QOA file", "wrong format",
        "broken frame", "cannot read it", "bad entry", "file too short" };
    return text[why < 7 ? why : 0];
}

/* ---- all of it ------------------------------------------------------------ */

int music_poll(music_t *m, unsigned controls, uint32_t frames)
{
    unsigned pressed = controls & ~(unsigned)m->held;
    m->held = (uint8_t)controls;

    uint32_t status = hal_music_read(MR_STATUS);
    uint32_t table = hal_music_read(MR_TABLE);
    unsigned state = status & 7;

    if (!(table >> 31)) {
        /* none, or the system software has taken it back to change files */
        if (m->table) {
            m->table = 0;
            forget(m);
        }
        if (pressed & MUSIC_ONOFF) {
            m->off = !m->off;
            control(m);
        }
        return say(m, m->off && m->started ? "Music off: F5 turns it on" : "", -1, 0);
    }

    uint8_t generation = (uint8_t)(table >> 16);
    uint16_t count = (uint16_t)(table & 0x3ff);
    if (!m->table || generation != m->generation || count != m->count) {
        /* tracks added at the end leave the order as it is; a table that came
         * after the core had stopped is a new one */
        if (!m->table || count < m->count ||
            (state == MS_NOTHING && !(status & STATUS_CHANGING))) {
            forget(m);
            if (!m->table)
                m->random ^= hal_random() ^ frames;
        }
        m->named = -1;
        m->table = 1;
        m->generation = generation;
        m->count = count;
    }

    if (pressed & MUSIC_ONOFF) {
        m->off = !m->off;
        m->paused = 0;
        if (m->off) {
            control(m);
            stop(m);
        } else
            m->current = -1;
    } else if (!m->off) {
        if (pressed & MUSIC_PAUSE) {
            m->paused = !m->paused;
            control(m);
        }
        int step = (pressed & MUSIC_NEXT) ? 1 : (pressed & MUSIC_PREVIOUS) ? -1 : 0;
        if (step) {
            m->paused = 0;
            m->failures = 0;
            play(m, step);
        }
    }
    if (m->off)
        return say(m, "Music off: F5 turns it on", -1, 0);

    /* what the player has done */
    status = hal_music_read(MR_STATUS);
    state = status & 7;
    if (!(status & STATUS_CHANGING)) {
        if (m->current >= 0 && m->next_written &&
            !(hal_music_read(MR_NEXT) & NEXT_SET)) {
            /* it has gone on to the next by itself */
            int i = (int)(hal_music_read(MR_PLAY) & 0x1ff);
            take(m, i, 1);
            m->current = (int16_t)i;
            m->upcoming = -1;
            m->next_written = 0;
            m->way = 1;
            m->failures = 0;
            plan(m);
        } else if (m->current < 0 || state == MS_NOTHING) {
            play(m, 1);                 /* the first, or after being stopped */
        } else if (state == MS_ENDED) {
            m->failures = 0;
            play(m, 1);
        } else if (state == MS_FAILED) {
            if (!m->failing) {
                m->failing = 1;
                m->failed_at = frames;
                if (m->failures < 100)
                    m->failures++;
            } else if (frames - m->failed_at >=
                       (m->failures >= MUSIC_FAIL_MANY ? MUSIC_FAIL_LONG
                                                       : MUSIC_FAIL_SHOWN)) {
                /* on, the way it was going; at the start of what is kept there
                 * is no further back */
                play(m, m->way < 0 && m->at ? -1 : 1);
            }
        } else if (state == MS_PLAYING)
            m->failures = 0;
        status = hal_music_read(MR_STATUS);
        state = status & 7;
    }

    if (m->current < 0)
        return say(m, "", -1, 0);
    if (m->paused)
        return say(m, "Paused: ", m->current, 0);
    if (m->failing)
        return say(m, "Failed: ", m->current, reason(status >> 8 & 15));
    if (!(status & STATUS_CHANGING) && state == MS_PLAYING)
        return say(m, "Playing: ", m->current, 0);
    return say(m, "Next: ", m->current, 0);
}
