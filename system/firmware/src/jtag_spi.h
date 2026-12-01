/*
  jtag_spi.h

  The configuration flash of a GW2A reached through its JTAG port, the way
  openFPGALoader does it (Gowin::spi_put): with the SRAM erased, instruction
  0x16, and from Exit2-DR each pass through Shift-DR is one selection of the
  chip. JTAG shifts the least significant bit first, SPI the most, so every byte
  is turned round; what comes back is one bit late.

  Built as a stream of MPSSE commands for the USB bridge. No platform code: the
  Mac test (system/tests/menu_update) stands in for the bridge, the TAP and the
  chip.
*/
#ifndef JTAG_SPI_H
#define JTAG_SPI_H

#include <stdbool.h>
#include <stdint.h>

typedef struct {
  void *ctx;
  // one transfer to the bridge, and exactly "length" bytes of answer from it
  bool (*write)(void *ctx, const uint8_t *data, int length);
  bool (*read)(void *ctx, uint8_t *data, int length);
} jspi_pipe_t;

#define JSPI_MOST_OUT  264      // command, address and a page
#define JSPI_MOST_IN   4096     // received in one selection
#define JSPI_CHUNK     60       // answers must fit one USB packet of the bridge

// One selection: sends exactly these bytes and no clock more. Both parts
// together at most JSPI_MOST_OUT. The TAP starts and ends in Run-Test/Idle (or
// starts in Test-Logic-Reset).
bool jspi_write(const jspi_pipe_t *pipe, const uint8_t *command, int length,
                const uint8_t *data, int data_length);

// One selection: sends the command (at most 8 bytes), then receives. Clocks the
// chip two bytes further than what is received, so only for commands that read.
bool jspi_read(const jspi_pipe_t *pipe, const uint8_t *command, int length,
               uint8_t *into, int in_length);

#endif
