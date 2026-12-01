/* The lines are open drain: they are only ever pulled low or let go. */
#include "screen.h"

#define LINES           (*(volatile uint32_t *)0x2000002c)
#define PULL_SCL        1       /* write: hold that line low */
#define PULL_SDA        2
#define IS_SCL          1       /* read: the line's level */
#define IS_SDA          2
#define HALF_BIT        60      /* turns of the loop, tens of microseconds */
#define STRETCH         2000    /* turns a screen may hold the clock low */

static uint32_t pulled;

static void pause(void)
{
    for (volatile int i = 0; i < HALF_BIT; i++)
        ;
}

static void sda(int high)
{
    pulled = high ? pulled & ~PULL_SDA : pulled | PULL_SDA;
    LINES = pulled;
    pause();
}

static void scl(int high)
{
    pulled = high ? pulled & ~PULL_SCL : pulled | PULL_SCL;
    LINES = pulled;
    if (high)
        for (int i = 0; i < STRETCH && !(LINES & IS_SCL); i++)
            ;
    pause();
}

static void start(void)         /* also a repeated start */
{
    sda(1);
    scl(1);
    sda(0);
    scl(0);
}

static void stop(void)
{
    sda(0);
    scl(1);
    sda(1);
}

static int bit(int out)
{
    sda(out);
    scl(1);
    int in = (LINES & IS_SDA) != 0;
    scl(0);
    return in;
}

/* sends a byte; 0 if it was acknowledged */
static int put(uint8_t byte)
{
    for (int i = 7; i >= 0; i--)
        bit(byte >> i & 1);
    return bit(1);
}

static uint8_t get(int more)
{
    uint8_t byte = 0;
    for (int i = 0; i < 8; i++)
        byte = (uint8_t)(byte << 1 | bit(1));
    bit(!more);
    return byte;
}

int screen_read_edid(uint8_t *edid)
{
    pulled = 0;
    LINES = pulled;
    start();
    if (put(0xa0) || put(0x00)) {       /* the EDID memory, from byte 0 */
        stop();
        return -1;
    }
    start();
    if (put(0xa1)) {
        stop();
        return -1;
    }
    uint8_t sum = 0;
    for (int i = 0; i < EDID_BYTES; i++) {
        edid[i] = get(i < EDID_BYTES - 1);
        sum = (uint8_t)(sum + edid[i]);
    }
    stop();
    /* 00 FF FF FF FF FF FF 00, and the block adds up to nothing */
    if (sum || edid[0] || edid[7])
        return -1;
    for (int i = 1; i < 7; i++)
        if (edid[i] != 0xff)
            return -1;
    return 0;
}
