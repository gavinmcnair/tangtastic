// A file the card keeps a copy of from the server: cores (menu.c) and the
// music folder (music_sync.c). Fetched again only when the server's size or
// date has changed. Beside the copy a small record "<size> <the server's date>"
// is written once the whole file is on the card, so a half fetched one is not
// believed. Plain C; the card and the network come in through cc_env_t.
#ifndef CARD_COPY_H
#define CARD_COPY_H
#include <stdbool.h>
#include <stdint.h>

#define CC_DATE 40
#define CC_LINE 160     // a record's text

typedef struct {
  void *ctx;
  // up to max bytes of a file; how many, or -1 if there is none
  int (*read)(void *ctx, const char *path, void *into, int max);
  bool (*write)(void *ctx, const char *path, const void *from, int bytes);
  void (*remove)(void *ctx, const char *path);
  // the file's size, or -1 if there is none
  long (*size)(void *ctx, const char *path);
  // what the server says of the file now; false if it does not answer
  bool (*look)(void *ctx, const char *url, uint32_t *size, char date[CC_DATE]);
  // the common download (mcu_hw_http_download_to_file); makes any folder
  // the path needs. false if the whole file is not on the card.
  bool (*download)(void *ctx, const char *url, const char *path);
} cc_env_t;

typedef struct {
  bool have;            // a whole copy is on the card, with the numbers below
  bool server;          // the server answered
  bool fetched;         // it was downloaded now
  bool failed;          // a download was tried and did not complete
  uint32_t size;
  char date[CC_DATE];
} cc_result_t;

// Brings the card's copy at "path" up to date; "record" is its record. Files
// above "most" bytes are not fetched. With "drop_failed" what a failed download
// left is removed.
void card_copy_refresh(const cc_env_t *env, const char *url, const char *path,
                       const char *record, uint32_t most, bool drop_failed,
                       cc_result_t *r);
#endif
