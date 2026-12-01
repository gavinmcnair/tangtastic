// The ball plane: where its balls are in each picture of its loop. The menu
// program works that out, a picture ahead, and the core draws them
// (rtl/vis_balls.v). The Mac's preview and the picture check use the same code.
#ifndef BALLS_H
#define BALLS_H

#include <stdint.h>

#define BALLS           81
#define BALLS_SHOW      384     /* pictures a shape is held, */
#define BALLS_CHANGE    256     /* and pictures into the next */
#define BALLS_SHAPES    5
#define BALLS_LOOP      (BALLS_SHAPES * (BALLS_SHOW + BALLS_CHANGE))

/* A ball: the middle x 0..2047 and y (signed, 11 bits), the radius up to 31,
 * which of the four colours, and how deep, 0 nearest .. 7. The core draws them
 * in the order it is given them: the deepest first (balls_hand_over's order). */
#define BALL(x, y, r, kind, depth) \
    (((uint32_t)(x) & 0x7ff) | ((uint32_t)(y) & 0x7ff) << 11 | \
     (uint32_t)(r) << 22 | (uint32_t)(kind) << 27 | (uint32_t)(depth) << 29)
#define BALL_DEPTH(b)   ((b) >> 29)

/* the balls as the core is to have them: the deepest first */
static inline void balls_deepest_first(const uint32_t ball[BALLS],
                                       volatile uint32_t to[BALLS])
{
    int at = 0;
    for (int deep = 7; deep >= 0; deep--)
        for (int n = 0; n < BALLS; n++)
            if ((int)BALL_DEPTH(ball[n]) == deep)
                to[at++] = ball[n];
}

/* picture "clock" (below BALLS_LOOP): the balls, in no order of depth, and the
 * four colours */
void balls_at(unsigned clock, uint32_t ball[BALLS], uint32_t colour[4]);

#endif
