/* What the screen says about itself: its EDID, read over the HDMI socket's
 * two I2C lines (pins 53 clock, 52 data; level shifted on the board). */
#ifndef SCREEN_H
#define SCREEN_H

#include <stdint.h>

#define EDID_BYTES 128

/* reads the screen's first EDID block; 0 if a sound one was read */
int screen_read_edid(uint8_t *edid);

#endif
