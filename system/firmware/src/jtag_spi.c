// see jtag_spi.h
#include <string.h>
#include "jtag_spi.h"

#define TMS_ONLY     0x4b       // clock TMS, TDI held at bit 7, nothing read
#define BYTES_OUT    0x19       // LSB first, write only
#define BYTES_BOTH   0x39       // LSB first, write and read
#define BITS_OUT     0x1b
#define SEND_NOW     0x87

static uint8_t turned(uint8_t b) {
  b = (uint8_t)(((b & 0x55) << 1) | ((b & 0xaa) >> 1));
  b = (uint8_t)(((b & 0x33) << 2) | ((b & 0xcc) >> 2));
  return (uint8_t)((b << 4) | (b >> 4));
}

static int tms(uint8_t *to, int bits, uint8_t value) {
  to[0] = TMS_ONLY;
  to[1] = (uint8_t)(bits - 1);
  to[2] = value;
  return 3;
}

// instruction 0x16, then to Shift-DR by way of Exit2-DR
static int enter(uint8_t *to) {
  int n = 0;
  n += tms(to + n, 6, 0x80);            // stay in (or come to) Run-Test/Idle
  n += tms(to + n, 4, 0x80 | 0x03);     // to Shift-IR
  to[n++] = BITS_OUT;                   // seven bits of the instruction
  to[n++] = 6;
  to[n++] = 0x16;
  n += tms(to + n, 1, 0x01);            // the eighth, to Exit1-IR
  n += tms(to + n, 2, 0x80 | 0x01);     // to Run-Test/Idle
  n += tms(to + n, 6, 0x80);            // and a few clocks there
  n += tms(to + n, 5, 0x80 | 0x15);     // to Exit2-DR
  n += tms(to + n, 1, 0x80);            // to Shift-DR
  return n;
}

// the last byte of a selection: seven bits, the eighth leaving Shift-DR
static int leave(uint8_t *to, uint8_t last) {
  int n = 0;
  to[n++] = BITS_OUT;
  to[n++] = 6;
  to[n++] = last;
  n += tms(to + n, 1, (uint8_t)((last & 0x80) | 0x01));   // to Exit1-DR
  n += tms(to + n, 2, 0x80 | 0x01);                       // to Run-Test/Idle
  return n;
}

bool jspi_write(const jspi_pipe_t *pipe, const uint8_t *command, int length,
                const uint8_t *data, int data_length) {
  static uint8_t b[JSPI_MOST_OUT + 64];
  int total = length + data_length;
  if(length < 1 || data_length < 0 || total > JSPI_MOST_OUT) return false;
  int n = enter(b);
  if(total > 1) {
    b[n++] = BYTES_OUT;
    b[n++] = (uint8_t)(total - 2);
    b[n++] = (uint8_t)((total - 2) >> 8);
    for(int i = 0; i < total - 1; i++)
      b[n++] = turned(i < length ? command[i] : data[i - length]);
  }
  int last = total - 1;
  n += leave(b + n, turned(last < length ? command[last] : data[last - length]));
  return pipe->write(pipe->ctx, b, n);
}

bool jspi_read(const jspi_pipe_t *pipe, const uint8_t *command, int length,
               uint8_t *into, int in_length) {
  static uint8_t b[JSPI_CHUNK + 64], got[JSPI_CHUNK];
  if(length < 1 || length > 8 || in_length < 1 || in_length > JSPI_MOST_IN) return false;
  // every bit wanted arrives in whole bytes: one more than sent and wanted, for
  // the bit it is late; the byte that leaves Shift-DR is not looked at
  int full = length + in_length + 1;
  uint8_t previous = 0;
  for(int at = 0; at < full; ) {
    int chunk = full - at < JSPI_CHUNK ? full - at : JSPI_CHUNK;
    int n = at ? 0 : enter(b);
    b[n++] = BYTES_BOTH;
    b[n++] = (uint8_t)(chunk - 1);
    b[n++] = 0;
    for(int i = 0; i < chunk; i++)
      b[n++] = at + i < length ? turned(command[at + i]) : 0;
    if(at + chunk == full) n += leave(b + n, 0);  // and out, in the same transfer
    b[n++] = SEND_NOW;
    if(!pipe->write(pipe->ctx, b, n) || !pipe->read(pipe->ctx, got, chunk))
      return false;
    for(int i = 0; i < chunk; i++) {
      // byte k of the chip's answer: bits 1..7 of what came as byte k, and
      // bit 0 of the one after
      int k = at + i - 1;
      if(k >= length && k < length + in_length)
        into[k - length] = (uint8_t)(turned((uint8_t)(previous >> 1)) | (got[i] & 1));
      previous = got[i];
    }
    at += chunk;
  }
  return true;
}
