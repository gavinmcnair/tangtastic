/*
  download.h - the copy of a download to a file, and what it cost

  No FreeRTOS, lwIP or FatFs here: the caller brings them (dl_io_t), so the Mac
  can test it (system/tests/download).
*/

#ifndef DOWNLOAD_H
#define DOWNLOAD_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
  // up to "want" bytes of the body: how many, or 0 or less if no more will come
  int (*read)(void *ctx, uint8_t *into, int want);
  bool (*write)(void *ctx, const uint8_t *from, int n);
  uint64_t (*now_us)(void);
  void (*progress)(uint32_t done, uint32_t total);      // may be NULL
} dl_io_t;

// DL_BAD_DATA: a compressed copy that did not unpack to what it should
typedef enum { DL_OK, DL_NOT_OPENED, DL_NO_FILE, DL_READ_FAILED, DL_WRITE_FAILED,
               DL_BAD_DATA } dl_end_t;

// one download. The times are in microseconds
#define DL_NAME 40
typedef struct {
  char name[DL_NAME];
  uint32_t size, bytes;
  uint32_t reads;               // calls of read() that gave data
  uint32_t card_retries;        // sectors the card had to be given again
  uint64_t connect_us;          // asking the server, up to the end of its headers
  uint64_t prepare_us;          // making the file
  uint64_t net_us;              // waiting for the network
  uint64_t write_us;            // writing the card (with the wait for its lock);
                                // with a writing task: waiting for it
  uint64_t writer_us;           // that task's time writing the card, or 0
  uint64_t screen_us;           // telling the screen how far it is
  uint64_t total_us;            // all of it, closing the file included
  dl_end_t end;
  bool wifi_awake;              // Wi-Fi power saving was off for it
  uint32_t packed;              // bytes of a compressed copy received; 0: plain
  uint64_t unpack_us;           // unpacking it
  uint32_t head_us;             // asking about the file before a compressed copy
  uint32_t free_least;          // least task memory free while bytes arrived
  const char *plain_why;        // why no compressed copy was used, or NULL
  char why[44];                 // what the server or network said of a failure
} dl_record_t;

// Copies "size" bytes. Every write but the last is exactly "cap" bytes, however
// the network cuts the data up: with cap a whole number of sectors FatFs then
// writes them as they are. A write of part of a sector into a file already at
// its full size makes it read that sector from the card first.
// Sets r's bytes, reads, net_us, write_us, screen_us and end.
dl_end_t dl_copy(const dl_io_t *io, void *ctx, uint32_t size, uint8_t *buffer, int cap,
                 dl_record_t *r);

// the last downloads
#define DL_KEPT 8
void dl_keep(const dl_record_t *r);
// download "index", 0 the newest, as one line of text. False when there is none
bool dl_line(int index, char *line, size_t cap);

#endif
