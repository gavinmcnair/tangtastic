/* The program in the core: the menu on the registers of rtl/cpu_system.v. */
#include "menu.h"
#include "balls.h"
#include "screen.h"

#define TEXT          ((volatile uint8_t *)0x10000000)
#define DISK_BUFFER   ((volatile uint32_t *)0x30000000)    /* a byte a word */
#define REGISTER(n)   (((volatile uint32_t *)0x20000000)[n])
#define REG_BAR         0
#define REG_BUTTONS     2
#define REG_FRAMES      3
#define REG_STATUS      4
#define REG_LEDS        5
#define REG_SECTOR      6
#define REG_GO          7
#define REG_FLASH_ADDRESS 8
#define REG_FLASH       9
#define REG_FLASH_DATA  10
#define REG_STATUS_ROW  12
#define REG_PICO_QUIET  13
#define REG_CLOCKS      14
#define REG_BANNER      15
#define REG_TOP         16
#define REG_VISUAL      17
#define REG_TOP_SPEED   18
#define BANNER_TEXT     3072    /* its characters: the text memory's end */
#define PLAYER          ((volatile uint32_t *)0x40000000)  /* music.h, MR_... */

#define STATUS_MOUNTED  2
#define STATUS_BUSY     4
#define DISK_FRAMES     240     /* give up on a sector after four seconds */

static int transfer(uint32_t sector, uint32_t command)
{
    uint32_t begun = REGISTER(REG_FRAMES);
    REGISTER(REG_SECTOR) = sector;
    REGISTER(REG_GO) = command;
    while (REGISTER(REG_STATUS) & STATUS_BUSY)
        if (REGISTER(REG_FRAMES) - begun > DISK_FRAMES) {
            REGISTER(REG_GO) = 0;
            return -1;
        }
    return 0;
}

int hal_disk_read(uint32_t sector, uint8_t *into)
{
    if (transfer(sector, 1))
        return -1;
    for (int i = 0; i < SECTOR; i++)
        into[i] = (uint8_t)DISK_BUFFER[i];
    return 0;
}

int hal_disk_write(uint32_t sector, const uint8_t *from)
{
    for (int i = 0; i < SECTOR; i++)
        DISK_BUFFER[i] = from[i];
    return transfer(sector, 2);
}

uint32_t hal_music_read(int reg)
{
    return PLAYER[reg];
}

void hal_music_write(int reg, uint32_t value)
{
    PLAYER[reg] = value;
}

uint32_t hal_random(void)
{
    return REGISTER(REG_CLOCKS);
}

void hal_put(int row, int col, uint8_t cell)
{
    TEXT[row * COLS + col] = cell;
}

void hal_banner(int at, uint8_t character, uint8_t effect)
{
    TEXT[BANNER_TEXT + 2 * at] = character;
    TEXT[BANNER_TEXT + 2 * at + 1] = effect;
}

void hal_banner_set(uint32_t value)
{
    REGISTER(REG_BANNER) = value;
}

void hal_top_set(uint32_t value)
{
    REGISTER(REG_TOP) = value;
}

void hal_top_speed(int32_t speed)
{
    REGISTER(REG_TOP_SPEED) = (uint32_t)speed;
}

/* the ball plane (rtl/vis_balls.v): 0..80 the balls, 128..131 their colours,
 * 132 take them up; read, 132 says whether that is still to come */
#define CORE_BALLS      ((volatile uint32_t *)0x50000000)

void hal_balls(const uint32_t *ball, const uint32_t *colour)
{
    balls_deepest_first(ball, CORE_BALLS);
    for (int k = 0; k < 4; k++)
        CORE_BALLS[128 + k] = colour[k];
    CORE_BALLS[132] = 1;
}

int hal_balls_taken(void)
{
    return !(CORE_BALLS[132] & 1);
}

void hal_visual(uint32_t value)
{
    REGISTER(REG_VISUAL) = value;
}

void hal_bar(int row)
{
    REGISTER(REG_BAR) = row < 0 ? 63u : (uint32_t)row;
}

int hal_pico_quiet(void)
{
    return (int)REGISTER(REG_PICO_QUIET);
}

void hal_bar_slide(int row)
{
    REGISTER(REG_BAR) = (uint32_t)row | 0x100u;
}

#ifdef AUTOTEST_SYSTEM
/* A test build that works the menu by itself, for checking on the board
 * without anyone there: opens a system, then launches the named entry. */
static int starts(const char *name, const char *with)
{
    while (*with)
        if (*name++ != *with++)
            return 0;
    return 1;
}

static uint8_t autotest(const menu_t *menu, uint32_t frames)
{
    static uint32_t next;
    static int down;
    if (menu->state != STATE_LIST || frames < next)
        return down ? (down = 0) : 0;
    next = frames + 20;
    const char *wanted = menu->depth == 0 ? AUTOTEST_SYSTEM : AUTOTEST_GAME;
    down = 1;
    return starts(menu->entry[menu->selected].name, wanted) ? BUTTON_SELECT : BUTTON_DOWN;
}
#endif

/* ---- the board's flash (rtl/flash.v) ------------------------------------- */

#define FLASH_READ      2
#define FLASH_NEXT      3
#define FLASH_END       4
#define FLASH_ERASE     0xf1a50005u     /* with the key flash.v wants */
#define FLASH_PROGRAM   0xf1a50006u

/* runs a command; returns the status: bit 1 refused, 2 failed, 15:8 data */
static uint32_t flash(uint32_t command)
{
    uint32_t status;
    REGISTER(REG_FLASH) = command;
    while ((status = REGISTER(REG_FLASH)) & 1)
        ;
    return status;
}

#define FLASH_ID        1
#define FLASH_SERIAL    7

/* who made the board's flash, how big it is, and its factory number: reads */
void hal_board_id(uint8_t *to)
{
    uint32_t status = flash(FLASH_ID);
    for (int i = 0; i < 3; i++) {
        to[i] = (uint8_t)(status >> 8);
        if (i < 2)
            status = flash(FLASH_NEXT);
    }
    flash(FLASH_END);
    status = flash(FLASH_SERIAL);
    for (int i = 0; i < 8; i++) {
        to[3 + i] = (uint8_t)(status >> 8);
        if (i < 7)
            status = flash(FLASH_NEXT);
    }
    flash(FLASH_END);
}

uint32_t hal_flash_crc(uint32_t address, uint32_t size)
{
    return hal_flash_crc_part(0, address, size);
}

uint32_t hal_flash_crc_part(uint32_t before, uint32_t address, uint32_t size)
{
    static const uint32_t table[16] = {
        0x00000000, 0x1db71064, 0x3b6e20c8, 0x26d930ac,
        0x76dc4190, 0x6b6b51f4, 0x4db26158, 0x5005713c,
        0xedb88320, 0xf00f9344, 0xd6d6a3e8, 0xcb61b38c,
        0x9b64c2b0, 0x86d3d2d4, 0xa00ae278, 0xbdbdf21c };
    uint32_t crc = ~before;
    if (!size)
        return before;
    REGISTER(REG_FLASH_ADDRESS) = address;
    uint32_t status = flash(FLASH_READ);
    while (size--) {
        uint8_t byte = (uint8_t)(status >> 8);
        crc = table[(crc ^ byte) & 15] ^ (crc >> 4);
        crc = table[(crc ^ (byte >> 4)) & 15] ^ (crc >> 4);
        if (size)
            status = flash(FLASH_NEXT);
    }
    flash(FLASH_END);
    return ~crc;
}

int hal_flash_blank(uint32_t address, uint32_t size)
{
    int blank = 1;
    REGISTER(REG_FLASH_ADDRESS) = address;
    uint32_t status = flash(FLASH_READ);
    while (blank && size--) {
        blank = (status >> 8 & 0xff) == 0xff;
        if (size)
            status = flash(FLASH_NEXT);
    }
    flash(FLASH_END);
    return blank;
}

int hal_flash_erase(uint32_t address)
{
    REGISTER(REG_FLASH_ADDRESS) = address;
    return (flash(FLASH_ERASE) & 6) ? -1 : 0;
}

int hal_flash_program(uint32_t address, const uint8_t *from, int count)
{
    REGISTER(REG_FLASH_ADDRESS) = address;
    for (int i = 0; i < count; i++)
        REGISTER(REG_FLASH_DATA) = from[i];
    return (flash(FLASH_PROGRAM) & 6) ? -1 : 0;
}

int hal_screen_edid(uint8_t *edid)
{
    return screen_read_edid(edid);
}

#ifdef FLASHTEST
/* For the simulation only (sim/tb_fwflash.v): works the functions above on the
 * flash model and leaves what they said in the top row of the screen. */
static void flash_test(void)
{
    static uint8_t data[600];
    for (int i = 0; i < 600; i++)
        data[i] = (uint8_t)(i * 3 + 1);
    char result[8];
    result[0] = hal_flash_blank(0x300000, 600) ? 'Y' : 'N';
    result[1] = hal_flash_erase(0x300000) ? 'N' : 'Y';
    result[2] = hal_flash_program(0x300000, data, 256) ? 'N' : 'Y';
    result[3] = hal_flash_program(0x300100, data + 256, 256) ? 'N' : 'Y';
    result[4] = hal_flash_program(0x300200, data + 512, 88) ? 'N' : 'Y';
    result[5] = hal_flash_erase(0x000000) ? 'N' : 'Y';          /* refused */
    result[6] = hal_flash_blank(0x300000, 600) ? 'Y' : 'N';
    uint32_t crc = hal_flash_crc(0x300000, 600);
    for (int i = 0; i < 7; i++)
        hal_put(0, i, (uint8_t)result[i]);
    for (int i = 0; i < 8; i++)
        hal_put(0, 8 + i, (uint8_t)"0123456789ABCDEF"[crc >> (28 - 4 * i) & 15]);
    hal_put(0, 16, '.');
}
#endif

int main(void)
{
#ifdef FLASHTEST
    flash_test();
    for (;;)
        ;
#endif
    static menu_t menu;
    menu_init(&menu, (uint16_t)REGISTER(REG_BUTTONS), REGISTER(REG_FRAMES));
    /* what the program leaves free below the 4 KB kept for the stack
     * (link.ld), shown on the system page */
    extern char __bss_end[];
    menu.spare = 60 * 1024 - (uint32_t)(uintptr_t)__bss_end;

    for (;;) {
        uint32_t status = REGISTER(REG_STATUS);
        uint32_t frames = REGISTER(REG_FRAMES);
        uint16_t buttons = (uint16_t)REGISTER(REG_BUTTONS);
#ifdef AUTOTEST_SYSTEM
        static uint8_t test;
        static uint32_t tested;
        if (frames != tested) {         /* one step a frame */
            tested = frames;
            test = autotest(&menu, frames);
        }
        buttons |= test;
#endif
        menu_poll(&menu, buttons, frames, (status & STATUS_MOUNTED) != 0,
                  status >> 8 & 0xff);
        REGISTER(REG_LEDS) = (uint32_t)menu.state;
    }
}
