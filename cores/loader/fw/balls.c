// The balls show five shapes in turn and then begin again. Each shape is held
// with a movement of its own, then turns into the next: by bursting apart,
// wrapping into a globe, or bending into circles. A movement starts and ends at
// rest, flat on and in the middle. Every ball is part of every shape, placed
// where the shape's outline and body want it, not on a grid; a ball only snaps
// when the invader takes a step.
#include "balls.h"

/* The processor has no multiply: the core has one for it (rtl/cpu_system.v),
 * 18 bits by 18, signed. Constant factors are left to the compiler (shifts). */
#if defined(__riscv)
#define CORE_MUL ((volatile int32_t *)0x50000220)
static __attribute__((noinline)) int32_t mul(int32_t a, int32_t b)
{
    CORE_MUL[0] = a;
    CORE_MUL[1] = b;
    return CORE_MUL[2];
}
#else
static inline int32_t mul(int32_t a, int32_t b)
{
#ifdef BALLS_RANGE
    BALLS_RANGE(a);
    BALLS_RANGE(b);
#endif
    return a * b;
}
#endif

/* a sine, a whole turn in 1024, -511..511: straight lines between points a
 * 64th of a turn apart (never more than 2 from the true one) */
static __attribute__((noinline)) int wave(unsigned p)
{
    static const uint16_t quarter[17] = { 2, 52, 101, 150, 197, 242, 285, 325,
        362, 396, 426, 451, 473, 489, 501, 509, 512 };
    p &= 1023;
    unsigned along = p & 256 ? ~p & 255 : p & 255;
    int low = quarter[along >> 4];
    int size = low + (mul(quarter[(along >> 4) + 1] - low,
                          (int)(along & 15)) >> 4);
    return p & 512 ? -size : size;
}

enum { HEART, JOYSTICK, INVADER, PACMAN, GHOST };

/* Flat shapes are in units of 3 pixels from the middle, x then y.
 *
 * (Their tables are written by tools/place_balls.py.)
 *
 * The heart, joystick and ghost are the same on both sides: of the sheet of
 * nine columns of nine balls, the left four columns' places (x, y), then the
 * heights of the middle column's, which stand on the middle line; the right
 * four mirror the left. Round the outline the balls are at equal steps, within
 * it evenly spread (the heart's as hearts one within another, three balls lying
 * as one in the very middle), and each is given a place near its own in the
 * sheet, so that balls travel little and in order. */
#define SHAPE_BYTES 81
static const int8_t heart[SHAPE_BYTES] = {
    -60,-63, -71,-53, -78,-39, -64,-35, -78,-23, -72,-9, -63,4, -52,15, -40,26,
    -45,-69, -44,-55, -57,-48, -51,-29, -63,-21, -55,-8, -45,3, -33,14, -28,36,
    -30,-68, -29,-54, -44,-41, -32,-36, -44,-16, -34,-5, -22,5, -22,23, -17,46,
    -16,-62, -5,-50, -17,-44, -12,-30, -23,-25, -14,-13, -11,15, -10,34, -7,58,
    -36,-22,-8,3,3,3,25,45,72 };
static const int8_t joystick[SHAPE_BYTES] = {
    -25,-47, -25,-36, -45,28, -56,29, -64,36, -51,43, -65,48, -64,59, -56,67,
    -20,-58, -20,-25, -11,-18, -34,28, -31,40, -41,40, -51,53, -41,55, -45,68,
    -11,-65, -14,-41, -5,1, -5,19, -23,28, -21,40, -31,55, -23,68, -34,68,
    -10,-51, -10,-32, -5,-8, -5,10, -11,28, -10,40, -10,55, -21,55, -11,68,
    -68,-55,-41,-28,-15,28,40,55,68 };
/* the bottom row, 54, is the skirt's: it is waved; each eye is six white balls
 * (columns 2 and 3, rows 2..4) and a pupil (column 3, row 5) */
#define SKIRT 54
static const int8_t ghost[SHAPE_BYTES] = {
    -43,-50, -55,-29, -58,-18, -59,-6, -59,6, -59,18, -59,30, -59,42, -59,54,
    -34,-57, -50,-40, -44,-16, -42,1, -28,9, -43,19, -40,37, -39,54, -49,54,
    -23,-63, -31,-42, -31,-26, -31,-15, -25,-8, -13,3, -29,26, -29,54, -20,54,
    -12,-67, -15,-47, -25,-32, -18,-26, -18,-15, -25,-17, -14,21, -19,38, -10,54,
    -68,-52,-36,-22,-8,9,24,38,54 };

/* The invader is the Atari 2600's (one leg row of the first step left out): a
 * ball on each of its dots, the balls left over shared out behind them, so that
 * it is thick as it turns. Its two steps, bit 0 the left: */
static const uint8_t invader[2][9] = {
    { 0x3c, 0x7e, 0xd7, 0x7e, 0x3c, 0x24, 0x24, 0x42, 0x81 },
    { 0x3c, 0x7e, 0xeb, 0x7e, 0x3c, 0x24, 0x42, 0x5a, 0x24 } };

/* Pac-Man, and the circles: ball "du", "dv" of the sheet (-4..4) on the ring
 * that its square ring becomes, 54 pixels from the next. "mouth" opens a wedge
 * to the right (half of it, a whole turn in 1024; 0: whole circles), the ring's
 * balls drawing together on what is left; "turn" turns each ring against the
 * next. "l": across and down. */
static __attribute__((noinline)) void ring_place(int du, int dv, int mouth,
                                                 int turn, int *l)
{
    /* between two balls of a whole ring, and 65536 / (its balls - 1) */
    static const uint8_t step[5] = { 0, 128, 64, 43, 32 };
    static const uint16_t share[5] = { 0, 9362, 4369, 2849, 2114 };
    int au = du < 0 ? -du : du, av = dv < 0 ? -dv : dv;
    int ring = au > av ? au : av;
    if (!ring) {                /* the middle one draws back from the mouth */
        l[0] = -(mouth >> 3);
        l[1] = 0;
        return;
    }
    /* round the square ring, counted from the lower lip */
    int j = du >= dv ? 7 * ring + du + dv : 11 * ring - du - dv;
    if (j >= 8 * ring)
        j -= 8 * ring;
    /* straight lips: a ball is a wider angle of a smaller ring */
    int half = (step[ring] >> 1) + mouth;
    int from = mul(2 * j - 8 * ring + 1, 512 - half);   /* the far side */
    unsigned a = (unsigned)(512 + (mul(from, share[ring]) >> 16) +
                            (ring & 1 ? turn : -turn));
    l[0] = mul(ring * 18, wave(a + 256)) >> 9;
    l[1] = mul(ring * 18, wave(a)) >> 9;
}

/* The places a ball can glide to from its own in a shape: across, down and out
 * of the flat, in units of 3 pixels. "du", "dv" its place in the sheet, "n" its
 * number. A ball goes the short way, so that the sheet rolls up or bends round;
 * "swing" turns the circles to and fro, an eighth of a turn at most. */
static void shape_place(int shape, int n, int du, int dv, int swing, int l[3])
{
    if (shape == 1) {           /* the sheet's square rings become circles */
        ring_place(du, dv, 0, swing, l);
        l[2] = 0;
        return;
    }
    /* a globe; or the same blown apart, each ball a little off its line and
     * at a distance of its own */
    unsigned odd = (unsigned)mul(n, 397) & 1023;
    int burst = shape == 2;
    unsigned round = (unsigned)(du * 114 + (burst ? (int)(odd & 127) - 64 : 0));
    unsigned up = (unsigned)(dv * 51 + (burst ? (int)(odd >> 4 & 63) - 32 : 0));
    int far = burst ? 68 + (int)(odd >> 2 & 63) : 70;
    int wide = mul(far, wave(up + 256)) >> 9;
    l[0] = mul(wide, wave(round)) >> 9;
    l[1] = mul(far, wave(up)) >> 9;
    l[2] = mul(wide, wave(round + 256)) >> 9;
}

/* a rise from 0 to 255 over "length" pictures, setting off and arriving gently;
 * "step": 512 / length, in 64ths */
static __attribute__((noinline)) int ease(int q, int step)
{
    return (511 - wave((unsigned)((mul(q, step) >> 6) + 256))) >> 2;
}

/* 1433600 / d, whose answer is below 4096 */
static int nearness(int d)
{
    int rest = 1433600, q = 0;
    for (int bit = 11; bit >= 0; bit--)
        if (rest >= d << bit) {
            rest -= d << bit;
            q |= 1 << bit;
        }
    return q;
}

void balls_at(unsigned clock, uint32_t ball[BALLS], uint32_t colour[4])
{
    /* the heart's red goes on into the joystick; after the shapes' colours, the
     * white of the ghost's eyes and the pupils' blue */
    static const uint32_t lit[8] = { 0xff2840, 0xff2840, 0x40e050, 0xffd820,
                                     0xff60c0, 0xffffff, 0x2038ff, 0 };
    /* how each turns into the next: 1 circles, 2 a burst, 3 a globe */
    static const uint8_t change[BALLS_SHAPES] = { 2, 3, 1, 2, 3 };
    int which = 0, s = (int)clock;
    while (s >= BALLS_SHOW + BALLS_CHANGE) {
        s -= BALLS_SHOW + BALLS_CHANGE;
        which++;
    }
    int next = which + 1 < BALLS_SHAPES ? which + 1 : 0;
    enum { YAW, TILT, ROLL, ZOOM, ASIDE, DOWN };
    int move[6];                /* how the whole stands, by those names */
    move[YAW] = move[TILT] = move[ROLL] = 0;
    move[ZOOM] = move[ASIDE] = move[DOWN] = 0;
    int shape = 0, morph = 0, turned = 0, ripple = 0, fade = 0;
    int side = which;           /* whose flat shape the balls are at or near */

    if (s < BALLS_SHOW) {               /* the showcase */
        int end = s < BALLS_SHOW - s ? s : BALLS_SHOW - s;
        int w = ease(end > 64 ? 64 : end, 512);
        int half = wave((unsigned)(s * 341 >> 8));      /* out and back, once */
        /* what comes nearer: the heart as it beats, the joystick and Pac-Man
         * once, out and back */
        static const uint8_t nearer[BALLS_SHAPES] = { 20, 24, 0, 24, 0 };
        if (which == HEART)
            half = wave(8u * (unsigned)s);
        move[ZOOM] = -(mul(half, half) >> 9) * nearer[which];
        /* and the swaying: which shape, what of it, how fast and how far */
        static const uint8_t sway[8][4] = {
            { HEART, YAW, 3, 32 },
            { JOYSTICK, ROLL, 6, 16 },          /* rocking */
            { INVADER, ASIDE, 4, 64 },          /* marching */
            { INVADER, YAW, 3, 16 },
            { PACMAN, ASIDE, 3, 64 },           /* gliding across and back */
            { PACMAN, TILT, 5, 16 },
            { GHOST, DOWN, 5, 27 },             /* floating */
            { GHOST, YAW, 3, 32 } };
        for (int k = 0; k < 8; k++)
            if (sway[k][0] == which)
                move[sway[k][1]] = mul(wave((unsigned)mul(sway[k][2], s)),
                                       sway[k][3]) >> 8;
        /* the invader's sheet ripples as a flag, the ghost's as it floats */
        ripple = which == INVADER ? 1 : which == GHOST ? 2 : 0;
        for (int k = 0; k < 6; k++)
            move[k] = mul(move[k], w) >> 8;
        fade = w;
    } else {                            /* into the next shape */
        int q = s - BALLS_SHOW;
        shape = change[which];
        if (shape == 2)         /* out at once and slowing; gathered gently */
            morph = q < 64 ? wave(4u * (unsigned)q) >> 1
                  : q < 128 ? 255 : 255 - ease(q - 128, 256);
        else
            morph = q < 96 ? ease(q, 341)
                  : q < 160 ? 255 : 255 - ease(q - 160, 341);
        morph += morph >> 7;            /* 0..256 */
        if (q >= 128)           /* all the way over, so nothing shows */
            side = next;
        /* once round, from rest to rest */
        int spin = 4 * q - (wave(4u * (unsigned)q) * 82 >> 8);
        move[shape == 1 ? ROLL : YAW] = spin;
        move[TILT] = mul(wave(2u * (unsigned)q) >> 3, morph) >> 8;
        move[ZOOM] = -morph * (shape == 2 ? 48 : 40);
        turned = q < 64 ? 0 : q >= 192 ? 256 : (q - 64) * 2;
    }

    /* a ball's kind is its part of the ghost, the one shape of three colours:
     * 0 the body, 1 an eye's white, 2 a pupil */
    for (int kind = 0; kind < 4; kind++) {
        int own = kind ? GHOST + kind : GHOST;
        uint32_t here = lit[which == GHOST ? own : which];
        uint32_t there = lit[next == GHOST ? own : next];
        colour[kind] = 0;
        for (int bits = 0; bits < 24; bits += 8) {
            int from = (int)(here >> bits & 255);
            int to = (int)(there >> bits & 255);
            colour[kind] |= (uint32_t)(from + (mul(to - from, turned) >> 8)) << bits;
        }
    }

    int sa = wave((unsigned)move[YAW]), ca = wave((unsigned)move[YAW] + 256);
    int sb = wave((unsigned)move[TILT]), cb = wave((unsigned)move[TILT] + 256);
    int sc = wave((unsigned)move[ROLL]), cc = wave((unsigned)move[ROLL] + 256);
    int t1 = mul(sa, sb) >> 9;
    int u[3], v[3], normal[3];          /* the flat's directions, 511 long */
    u[0] = (mul(ca, cc) - mul(t1, sc)) >> 9;
    u[1] = (mul(ca, sc) + mul(t1, cc)) >> 9;
    u[2] = -(mul(sa, cb) >> 9);
    v[0] = -(mul(cb, sc) >> 9);
    v[1] = mul(cb, cc) >> 9;
    v[2] = sb;
    for (int k = 0; k < 3; k++) {       /* out of the flat */
        int a = k == 2 ? 0 : k + 1, b = k == 0 ? 2 : k - 1;
        normal[k] = (mul(u[a], v[b]) - mul(u[b], v[a])) >> 9;
    }
    /* Pac-Man chews, two bites a second. Between him and the circles his balls
     * stay on their rings: the rings come to rest, and then the mouth opens */
    int anim = s < BALLS_SHOW ? s : 0;
    int swing = wave(2u * (unsigned)s) >> 3;
    int mouth = mul(511 + wave(32u * (unsigned)anim + 256), 100) >> 10;
    int turn = 0, glide = morph;
    if (side == PACMAN && shape == 1) {
        int open = 256 - 2 * morph;     /* the second half of the way */
        if (open < 0)
            turn = mul(swing, -open) >> 8, open = 0;
        mouth = mul(mouth, open) >> 8;
        glide = 0;
    }
    const int8_t *table = side == HEART ? heart
                        : side == JOYSTICK ? joystick : ghost;
    uint8_t dot[40];            /* the invader's (36 at most), by columns */
    int dots = 0, from = 0, shared = 0;
    /* its dots as column * 16 + row; two steps a second */
    for (int at = 0; at < 8 * 16; at++)
        if ((at & 15) < 9 && invader[anim >> 5 & 1][at & 15] >> (at >> 4) & 1)
            dot[dots++] = (uint8_t)at;
    for (int n = 0, iu = 0, jv = 0; n < BALLS; n++, jv++) {
        if (jv == 9) {                  /* the next column */
            jv = 0;
            iu++;
        }
        int m = iu < 4 ? iu : 8 - iu;       /* columns from an edge */
        /* the ghost's ball: 0 its body, 1 white of an eye, 2 a pupil */
        int part = m == 3 && jv == 5 ? 2
                 : (m == 2 || m == 3) && jv >= 2 && jv <= 4;
        int flat[3] = { 0, 0, 0 }, l[3], p[3];
        if (side == PACMAN) {
            ring_place(iu - 4, jv - 4, mouth, turn, flat);
        } else if (side == INVADER) {
            flat[0] = 18 * (dot[from] >> 4) - 63;
            flat[1] = 18 * (dot[from] & 15) - 72;
            /* the balls shared among the dots in order; of those on one
             * dot the last, drawn over the rest, is in front */
            shared += dots;
            if (shared >= BALLS) {
                shared -= BALLS;
                from++;
            } else
                flat[2] = 16;
        } else {
            if (m == 4)
                flat[1] = table[72 + jv];
            else {
                const int8_t *at = table + 2 * (9 * m + jv);
                flat[0] = iu < 4 ? at[0] : -at[0];
                flat[1] = at[1];
            }
            if (side == GHOST) {
                if (flat[1] == SKIRT) {     /* four feet, shuffling */
                    int w = wave((unsigned)(12 * flat[0] + 16 * anim));
                    flat[1] += (w < 0 ? -w : w) >> 5;
                }
                if (part == 2 && s < BALLS_SHOW)
                    flat[0] -= move[YAW] >> 3;
            }
        }
        if (glide)
            shape_place(shape, n, iu - 4, jv - 4, swing, l);
        for (int k = 0; k < 3; k++)
            l[k] = glide ? flat[k] + (mul(l[k] - flat[k], glide) >> 8)
                         : flat[k];
        int height = 0;                     /* off the flat */
        if (ripple) {       /* a flag's, or a floating sheet's */
            int along = ripple == 1 ? 6 * l[0] + 3 * l[1] : 8 * l[1];
            height = wave((unsigned)(along - 12 * s)) >> 3;
            height = mul(height, fade) >> 8;
        }
        for (int k = 0; k < 3; k++) {
            int sum = mul(u[k], l[0]) + mul(v[k], l[1]);
            if (l[2])
                sum += mul(normal[k], l[2]);
            p[k] = 6 * sum >> 4;
            if (height)
                p[k] += mul(normal[k], height) >> 5;
        }
        int q = nearness((89600 + move[ZOOM] + p[2]) >> 6);
        int x = 640 + move[ASIDE] + (mul(p[0] >> 4, q) >> 12);
        int y = 350 + move[DOWN] + (mul(p[1] >> 4, q) >> 12);
        int r = 19 * (q >> 2) >> 8;
        int deep = 4 + (p[2] >> 12);        /* 0 nearest .. 7 */
        if (side == GHOST && part == 2 && morph < 128)
            deep = 0;                       /* over the white of the eye */
        if (deep & ~7)
            deep = deep < 0 ? 0 : 7;
        ball[n] = BALL(x, y, r, part, deep);
    }
}
