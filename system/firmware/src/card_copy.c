// See card_copy.h.
#include "card_copy.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

void card_copy_refresh(const cc_env_t *e, const char *url, const char *path,
                       const char *record, uint32_t most, bool drop_failed,
                       cc_result_t *r) {
  char line[CC_LINE], date[CC_DATE];
  memset(r, 0, sizeof(*r));

  int got = e->read(e->ctx, record, line, sizeof(line) - 1);
  if(got > 0) {
    line[got] = 0;
    uint32_t size = (uint32_t)strtoul(line, NULL, 10);
    char *space = strchr(line, ' ');
    if(space) snprintf(r->date, sizeof(r->date), "%.*s", CC_DATE - 1, space + 1);
    r->size = size;
    r->have = size && size <= most && e->size(e->ctx, path) == (long)size;
  }

  uint32_t size = 0;
  date[0] = 0;
  r->server = e->look(e->ctx, url, &size, date);
  if(!r->server) return;
  if(r->have && r->size == size && !strcmp(r->date, date)) return;

  r->have = false;
  if(!size || size > most) return;
  e->remove(e->ctx, record);
  if(!e->download(e->ctx, url, path)) {
    r->failed = true;
    if(drop_failed) e->remove(e->ctx, path);
    return;
  }
  r->fetched = true;
  int n = snprintf(line, sizeof(line), "%lu %s", (unsigned long)size, date);
  r->have = e->write(e->ctx, record, line, n);
  r->size = size;
  snprintf(r->date, sizeof(r->date), "%s", date);
}
