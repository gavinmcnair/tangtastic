// See loader_service.h. The server's folders are laid out as
// <System>/disk/<files and folders>; games fetched earlier are on the card as
// library/<System>_<file>, with both parts URL encoded as the server writes
// them (menu.c, menu_launch_game).
#include "loader_service.h"
#include "loader_proto.h"

#include <stdio.h>
#include <string.h>
#include <strings.h>

#define SECTOR 512
#define ENTRY_BYTES (LP_MAX_ENTRIES * LP_ENTRY_SIZE)

typedef struct {
  uint8_t *entry;               // LP_MAX_ENTRIES of LP_ENTRY_SIZE
  int count;
  const char *path;             // the folder being listed, "" for the systems
  char system[3 * 40 + 1];      // its system, encoded
  bool root, disk_level;
  bool everything;              // keep folders a listing would hide
  // given, every file's name goes here instead of into the entries
  ls_item_t item;
  void *item_context;
  // reading the server's page: how much of '<a href="' has been seen, and
  // the link being collected (pieces may end anywhere)
  int matched;
  bool in_link;
  int length;
  char link[3 * LP_NAME_SIZE + 2];
} listing_t;

static uint8_t last_sequence;
static uint8_t last_type;       // of the latest request

// ---- names ----------------------------------------------------------------

// as Python's http.server writes links: unreserved characters stay
static bool encode(char *to, size_t size, const char *from, bool keep_slash) {
  static const char digits[] = "0123456789ABCDEF";
  size_t n = 0;
  for(; *from; from++) {
    unsigned char c = (unsigned char)*from;
    if((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
       c == '_' || c == '.' || c == '-' || c == '~' || (keep_slash && c == '/')) {
      if(n + 1 >= size) return false;
      to[n++] = (char)c;
    } else {
      if(n + 3 >= size) return false;
      to[n++] = '%';
      to[n++] = digits[c >> 4];
      to[n++] = digits[c & 15];
    }
  }
  to[n] = 0;
  return true;
}

static int hex(char c) {
  if(c >= '0' && c <= '9') return c - '0';
  if(c >= 'A' && c <= 'F') return c - 'A' + 10;
  if(c >= 'a' && c <= 'f') return c - 'a' + 10;
  return -1;
}

static bool decode(char *to, size_t size, const char *from, size_t length) {
  size_t n = 0;
  for(size_t i = 0; i < length; i++) {
    char c = from[i];
    if(c == '%' && i + 2 < length && hex(from[i+1]) >= 0 && hex(from[i+2]) >= 0) {
      c = (char)(hex(from[i+1]) << 4 | hex(from[i+2]));
      i += 2;
    }
    if(n + 1 >= size) return false;
    to[n++] = c;
  }
  to[n] = 0;
  return true;
}

// ---- collecting -----------------------------------------------------------

static uint8_t *find(listing_t *l, const char *name) {
  for(int i = 0; i < l->count; i++) {
    uint8_t *e = l->entry + i * LP_ENTRY_SIZE;
    if(!strcmp((char*)e + 4, name)) return e;
  }
  return NULL;
}

static uint8_t *add(listing_t *l, const char *name, uint8_t flags) {
  uint8_t *e = find(l, name);
  if(!e) {
    if(l->count >= LP_MAX_ENTRIES || strlen(name) >= LP_NAME_SIZE) return NULL;
    e = l->entry + l->count++ * LP_ENTRY_SIZE;
    memset(e, 0, LP_ENTRY_SIZE);
    strcpy((char*)e + 4, name);
  }
  e[0] |= flags;
  return e;
}

static void server_link(listing_t *l, const char *href) {
  size_t length = strlen(href);
  bool folder = length && href[length - 1] == '/';
  if(folder) length--;
  char name[LP_NAME_SIZE];
  if(!length || !decode(name, sizeof(name), href, length)) return;
  if(name[0] == '.' || name[0] == '/' || name[0] == '?' || strchr(name, '/')) return;
  if(l->item) {
    if(!folder) l->item(l->item_context, name);
  } else if(l->root) {
    // folders beginning '_' are not systems (_music: the menu's music)
    if(folder && name[0] != '_') add(l, name, LP_DIR | LP_ON_SERVER);
  } else if(l->everything || !folder || strcasecmp(name, "flash_layout")) {
    add(l, name, (folder ? LP_DIR : 0) | LP_ON_SERVER);
  }
}

static void server_data(void *context, const uint8_t *data, int length) {
  static const char marker[] = "<a href=\"";
  listing_t *l = context;
  for(int i = 0; i < length; i++) {
    char c = (char)data[i];
    if(!l->in_link) {
      if(c == marker[l->matched]) {
        if(++l->matched == (int)sizeof(marker) - 1) {
          l->in_link = true;
          l->length = 0;
        }
      } else
        l->matched = c == marker[0];
    } else if(c == '"') {
      // a link too long to hold is left out rather than cut short
      if(l->length < (int)sizeof(l->link)) {
        l->link[l->length] = 0;
        server_link(l, l->link);
      }
      l->in_link = false;
      l->matched = 0;
    } else if(l->length < (int)sizeof(l->link)) {
      l->link[l->length++] = c;
    }
  }
}

// a library file: "<system>_<file>", both encoded
static void card_item(void *context, const char *file) {
  listing_t *l = context;
  const char *split = strchr(file, '_');
  if(!split || split == file || !split[1]) return;
  char name[LP_NAME_SIZE];
  if(l->root) {
    if(!decode(name, sizeof(name), file, (size_t)(split - file))) return;
    uint8_t *e = add(l, name, LP_DIR);
    if(e && ++e[2] == 0) e[3]++;          // one more game on the card
    return;
  }
  size_t system = strlen(l->system);
  if((size_t)(split - file) != system || strncmp(file, l->system, system)) return;
  if(!decode(name, sizeof(name), split + 1, strlen(split + 1))) return;
  uint8_t *e = find(l, name);
  if(e) {
    if(!(e[0] & LP_DIR)) e[0] |= LP_ON_CARD;
  } else if(l->disk_level) {
    add(l, name, LP_ON_CARD);             // only on the card
  }
}

// pinned names ("!...", a system's desktop) first, then folders, then by name
static int order(const uint8_t *a, const uint8_t *b) {
  int pinned = (b[4] == '!') - (a[4] == '!');
  if(pinned) return pinned;
  int folders = (b[0] & LP_DIR) - (a[0] & LP_DIR);
  return folders ? folders : strcasecmp((const char*)a + 4, (const char*)b + 4);
}

static void sort(listing_t *l) {
  uint8_t moving[LP_ENTRY_SIZE];
  for(int i = 1; i < l->count; i++) {
    int j = i;
    memcpy(moving, l->entry + i * LP_ENTRY_SIZE, LP_ENTRY_SIZE);
    while(j > 0 && order(moving, l->entry + (j-1) * LP_ENTRY_SIZE) < 0) {
      memcpy(l->entry + j * LP_ENTRY_SIZE, l->entry + (j-1) * LP_ENTRY_SIZE, LP_ENTRY_SIZE);
      j--;
    }
    memcpy(l->entry + j * LP_ENTRY_SIZE, moving, LP_ENTRY_SIZE);
  }
}

// ---- replies --------------------------------------------------------------

static void put32(uint8_t *to, uint32_t value) {
  for(int i = 0; i < 4; i++) to[i] = (uint8_t)(value >> (8 * i));
}

// "needs": address, size and CRC32 of a wanted file, or NULL
static void reply_with(const ls_platform_t *p, uint8_t sequence, uint8_t state,
                       int count, uint8_t flags, const char *path,
                       const char *message, const uint32_t *needs) {
  uint8_t b[SECTOR];
  memset(b, 0, sizeof(b));
  memcpy(b, LP_REPLY_MAGIC, 4);
  b[4] = sequence;
  b[5] = state;
  b[6] = (uint8_t)count;
  b[7] = (uint8_t)(count >> 8);
  b[8] = flags;
  snprintf((char*)b + LP_PATH_AT, LP_PATH_SIZE, "%s", path);
  snprintf((char*)b + LP_MESSAGE_AT, LP_MESSAGE_SIZE, "%s", message);
  if(needs)
    for(int i = 0; i < 3; i++) put32(b + LP_NEEDS_AT + 4 * i, needs[i]);
  p->write(LP_REPLY_SECTOR, b);
}

static void reply(const ls_platform_t *p, uint8_t sequence, uint8_t state,
                  int count, uint8_t flags, const char *path, const char *message) {
  reply_with(p, sequence, state, count, flags, path, message, NULL);
}

static void list_folder(const ls_platform_t *p, uint8_t sequence, const char *path) {
  reply(p, sequence, LP_BUSY, 0, 0, path, "READING THE FOLDER");
  static listing_t l;              // too big for the stack
  memset(&l, 0, sizeof(l));
  l.path = path;
  l.root = !path[0];
  const char *slash = strchr(path, '/');
  if(!l.root) {
    char system[40];
    size_t n = slash ? (size_t)(slash - path) : strlen(path);
    if(n >= sizeof(system)) n = sizeof(system) - 1;
    memcpy(system, path, n);
    system[n] = 0;
    encode(l.system, sizeof(l.system), system, false);
    l.disk_level = slash && !strcmp(slash, "/disk");
  }
  l.entry = p->allocate(ENTRY_BYTES);
  if(!l.entry) {
    reply(p, sequence, LP_FAILED, 0, 0, path, "OUT OF MEMORY");
    return;
  }

  char url[3 * LP_PATH_SIZE + 2] = "";
  if(!l.root) {
    encode(url, sizeof(url) - 1, path, true);
    strcat(url, "/");
  }
  bool online = p->server_get(url, server_data, &l);
  if(!online) l.count = 0;                // never show half a listing
  p->card_list(card_item, &l);
  sort(&l);

  bool written = true;
  for(int s = 0; s * SECTOR < l.count * LP_ENTRY_SIZE; s++) {
    uint8_t b[SECTOR];
    int bytes = l.count * LP_ENTRY_SIZE - s * SECTOR;
    memset(b, 0, sizeof(b));
    memcpy(b, l.entry + s * SECTOR, bytes < SECTOR ? bytes : SECTOR);
    written = written && p->write(LP_ENTRY_SECTOR + s, b);
  }
  p->release(l.entry);
  if(written)
    reply(p, sequence, LP_LISTING, l.count, online ? 0 : LP_FLAG_OFFLINE, path, "");
  else
    reply(p, sequence, LP_FAILED, 0, 0, path, "COULD NOT WRITE THE LIST TO THE CARD");
}

// ---- files wanted in the flash --------------------------------------------

// zlib's CRC32, continued from "crc" (start with 0)
static uint32_t crc32_of(uint32_t crc, const uint8_t *data, int length) {
  static const uint32_t table[16] = {
    0x00000000, 0x1db71064, 0x3b6e20c8, 0x26d930ac,
    0x76dc4190, 0x6b6b51f4, 0x4db26158, 0x5005713c,
    0xedb88320, 0xf00f9344, 0xd6d6a3e8, 0xcb61b38c,
    0x9b64c2b0, 0x86d3d2d4, 0xa00ae278, 0xbdbdf21c };
  crc = ~crc;
  for(int i = 0; i < length; i++) {
    crc = table[(crc ^ data[i]) & 15] ^ (crc >> 4);
    crc = table[(crc ^ (data[i] >> 4)) & 15] ^ (crc >> 4);
  }
  return ~crc;
}

// the address in "name_0x300000.bin" (or .img, .rom: any short ending), if
// the name is made that way and the address is one a file may go to
static bool flash_address(const char *name, uint32_t *address) {
  const char *dot = strrchr(name, '.');
  if(!dot || !dot[1] || strlen(dot) > 5 || dot - name < 10) return false;
  const char *tail = dot - 9;
  if(strncmp(tail, "_0x", 3)) return false;
  uint32_t a = 0;
  for(int i = 3; i < 9; i++) {
    char c = tail[i];
    int digit = hex(c >= 'a' && c <= 'f' ? (char)(c - 32) : c);
    if(digit < 0) return false;
    a = a << 4 | (uint32_t)digit;
  }
  *address = a;
  return a >= LP_FLASH_FIRST && a < LP_FLASH_END && !(a % LP_FLASH_BLOCK);
}

#define MOST_NEEDS 6

typedef struct {
  char file[MOST_NEEDS][LP_NAME_SIZE];
  int count;
  const char *system;           // encoded
} needs_t;

static void need_add(needs_t *n, const char *file) {
  uint32_t address;
  if(!flash_address(file, &address)) return;
  int at = 0;
  while(at < n->count && strcmp(n->file[at], file) < 0) at++;
  if(at < n->count && !strcmp(n->file[at], file)) return;
  if(n->count == MOST_NEEDS) return;
  memmove(n->file[at + 1], n->file[at], (size_t)(n->count - at) * LP_NAME_SIZE);
  strcpy(n->file[at], file);
  n->count++;
}

// a card copy: "<system>_<file>", both encoded
static void need_item(void *context, const char *name) {
  needs_t *n = context;
  size_t system = strlen(n->system);
  char file[LP_NAME_SIZE];
  if(strncmp(name, n->system, system) || name[system] != '_') return;
  if(decode(file, sizeof(file), name + system + 1, strlen(name + system + 1)))
    need_add(n, file);
}

// the file the loader was last told of, for the pieces it may ask for
static struct {
  bool valid;
  bool served;                  // described from the server's copy
  bool held;                    // the card's copy has been found to match
  int which;
  uint32_t size, crc;
  char path[LP_PATH_SIZE];
  char card[3 * 40 + 3 * LP_NAME_SIZE + 2];
  char url[3 * 40 + 3 * LP_NAME_SIZE + 20];
} wanted;

typedef struct { uint32_t crc, size; } sum_t;

static void sum_data(void *context, const uint8_t *data, int length) {
  sum_t *s = context;
  s->crc = crc32_of(s->crc, data, length);
  s->size += (uint32_t)length;
}

static bool card_sum(const ls_platform_t *p, const char *name, sum_t *s) {
  static uint8_t b[8 * SECTOR];     // each read opens the file: make few
  s->crc = s->size = 0;
  for(;;) {
    int n = p->need_read(name, s->size, b, (int)sizeof(b));
    if(n < 0 || s->size > LP_FLASH_LARGEST) return false;
    sum_data(s, b, n);
    if(n < (int)sizeof(b)) return s->size != 0;
  }
}

// Finds the system's flash file number "which": the server's present version,
// or without the server the card's copy. The card is only filled if the file
// has to be written (hold_copy). 1: it is described, described in "needs" and
// "name"; 0: there is no such file; -1: failed, see "why".
static int prepare(const ls_platform_t *p, const char *path, int which,
                   uint32_t *needs, char *name, const char **why) {
  static needs_t n;
  static listing_t l;
  static char system[3 * 40 + 1], url[3 * 40 + 20];
  char folder[40];
  const char *slash = strchr(path, '/');
  size_t length = slash ? (size_t)(slash - path) : strlen(path);
  wanted.valid = false;
  *why = "THE NAME IS TOO LONG";
  if(!length || length >= sizeof(folder)) return -1;
  memcpy(folder, path, length);
  folder[length] = 0;
  if(!encode(system, sizeof(system), folder, false)) return -1;

  memset(&n, 0, sizeof(n));
  n.system = system;
  // what the server has: look for the folder before asking for it, as a
  // missing one would count as the server being away
  memset(&l, 0, sizeof(l));
  l.everything = true;
  l.path = path;
  l.entry = p->allocate(ENTRY_BYTES);
  *why = "OUT OF MEMORY";
  if(!l.entry) return -1;
  snprintf(url, sizeof(url), "%s/", system);
  bool online = p->server_get(url, server_data, &l);
  if(online && find(&l, "flash_layout")) {
    l.count = l.matched = l.length = 0;
    l.in_link = false;
    snprintf(url, sizeof(url), "%s/flash_layout/", system);
    online = p->server_get(url, server_data, &l);
    for(int i = 0; online && i < l.count; i++)
      need_add(&n, (const char*)l.entry + i * LP_ENTRY_SIZE + 4);
  }
  p->release(l.entry);
  // what the server says goes; the card's copies stand in only without it
  if(!online) p->need_list(need_item, &n);
  if(which >= n.count) return 0;

  const char *file = n.file[which];
  char encoded[3 * LP_NAME_SIZE];
  *why = "THE NAME IS TOO LONG";
  if(!encode(encoded, sizeof(encoded), file, false)) return -1;
  snprintf(wanted.card, sizeof(wanted.card), "%s_%s", system, encoded);
  snprintf(wanted.url, sizeof(wanted.url), "%s/flash_layout/%s", system, encoded);

  sum_t found = {0, 0};
  wanted.served = online && p->server_get(wanted.url, sum_data, &found) && found.size;
  wanted.held = false;
  if(!wanted.served) {
    wanted.held = card_sum(p, wanted.card, &found);
    *why = "A NEEDED FILE IS NOT ON THE CARD";
    if(!wanted.held) return -1;
  }

  flash_address(file, &needs[0]);
  needs[1] = found.size;
  needs[2] = found.crc;
  *why = "A NEEDED FILE IS TOO BIG";
  if(found.size > LP_FLASH_LARGEST || found.size > LP_FLASH_END - needs[0]) return -1;
  snprintf(name, LP_MESSAGE_SIZE, "%s", file);
  wanted.valid = true;
  wanted.which = which;
  wanted.size = found.size;
  wanted.crc = found.crc;
  snprintf(wanted.path, sizeof(wanted.path), "%s", path);
  return 1;
}

// makes the card hold exactly what was described, before it is written
static const char *hold_copy(const ls_platform_t *p) {
  sum_t card;
  if(card_sum(p, wanted.card, &card) && card.crc == wanted.crc &&
     card.size == wanted.size)
    return NULL;
  if(!wanted.served || !p->need_fetch(wanted.url, wanted.card))
    return "COULD NOT DOWNLOAD A NEEDED FILE";
  if(!card_sum(p, wanted.card, &card) || card.crc != wanted.crc ||
     card.size != wanted.size)
    return "THE CARD'S COPY OF A NEEDED FILE IS WRONG";
  return NULL;
}

static void send_piece(const ls_platform_t *p, uint8_t sequence, const char *path,
                       int which, uint32_t piece) {
  static uint8_t b[SECTOR];
  uint32_t offset = piece * LP_PIECE_BYTES;
  if(!wanted.valid || which != wanted.which || strcmp(path, wanted.path) ||
     offset >= wanted.size) {
    reply(p, sequence, LP_FAILED, 0, 0, path, "LOST TRACK OF THE FILE TO BE WRITTEN");
    return;
  }
  if(!wanted.held) {
    reply(p, sequence, LP_BUSY, 0, 0, path, "FETCHING THE FILE");
    const char *why = hold_copy(p);
    if(why) {
      reply(p, sequence, LP_FAILED, 0, 0, path, why);
      return;
    }
    wanted.held = true;
  }
  uint32_t bytes = wanted.size - offset;
  if(bytes > LP_PIECE_BYTES) bytes = LP_PIECE_BYTES;
  for(uint32_t done = 0; done < bytes; done += SECTOR) {
    int want = bytes - done < SECTOR ? (int)(bytes - done) : SECTOR;
    memset(b, 0, sizeof(b));
    if(p->need_read(wanted.card, offset + done, b, want) != want ||
       !p->write(LP_PIECE_SECTOR + done / SECTOR, b)) {
      reply(p, sequence, LP_FAILED, 0, 0, path, "COULD NOT READ A NEEDED FILE");
      return;
    }
  }
  reply(p, sequence, LP_PIECE_READY, (int)bytes, 0, path, "");
}

// ---- settings pages -------------------------------------------------------

typedef struct {
  const ls_platform_t *p;
  uint8_t sector[SECTOR];
  int count;
  bool failed;
  bool live;
} page_out_t;

static void page_flush(page_out_t *out) {
  if(!out->p->write(LP_PIECE_SECTOR + (out->count - 1) / (SECTOR / LP_ENTRY_SIZE),
                    out->sector))
    out->failed = true;
}

// a line too wide for the smallest screen goes on over further ones
static void page_line(void *context, uint8_t kind, uint8_t action, const char *text) {
  page_out_t *out = context;
  if(kind == LP_LINE_LIVE) {
    out->live = true;
    return;
  }
  do {
    if(out->count >= LP_PAGE_LINES) return;
    size_t n = strlen(text), take = n;
    if(n > LP_LINE_WIDTH) {
      take = LP_LINE_WIDTH;
      while(take > 0 && text[take] != ' ') take--;
      if(!take) take = LP_LINE_WIDTH;
    }
    int slot = out->count % (SECTOR / LP_ENTRY_SIZE);
    if(!slot) memset(out->sector, 0, SECTOR);
    uint8_t *record = out->sector + slot * LP_ENTRY_SIZE;
    record[0] = kind;
    record[1] = action;
    memcpy(record + 4, text, take);
    out->count++;
    if(slot == SECTOR / LP_ENTRY_SIZE - 1) page_flush(out);
    text += take;
    while(*text == ' ') text++;
    kind = LP_LINE_TEXT;        // only the first line of an action is one
    action = 0;
  } while(*text);
}

static void send_page(const ls_platform_t *p, uint8_t sequence, uint8_t page,
                      uint8_t action) {
  static page_out_t out;        // too big for the stack
  memset(&out, 0, sizeof(out));
  out.p = p;
  reply(p, sequence, LP_BUSY, 0, 0, "", "WORKING...");
  const char *title = p->page ? p->page(page, action, page_line, &out) : NULL;
  if(out.count % (SECTOR / LP_ENTRY_SIZE)) page_flush(&out);
  if(!title || out.failed) {
    reply(p, sequence, LP_FAILED, 0, 0, "",
          title ? "COULD NOT WRITE THE PAGE" : "THERE IS NO SUCH PAGE");
    return;
  }
  reply(p, sequence, LP_PAGE_READY, out.count, out.live ? LP_FLAG_LIVE : 0, "", title);
  if(p->page_done) p->page_done(page, action);
}

// the launch that is under way, for ls_progress()
static struct {
  const ls_platform_t *p;
  const char *path;
  uint8_t sequence;
  int percent;
} launching;

void ls_progress(const char *what, uint32_t done, uint32_t total) {
  if(!launching.p || !total) return;
  int percent = (int)((uint64_t)done * 100 / total);
  if(percent == launching.percent) return;
  launching.percent = percent;
  char text[48];
  snprintf(text, sizeof(text), "DOWNLOADING %s %d%%", what, percent);
  reply(launching.p, launching.sequence, LP_LAUNCHING, 0, 0, launching.path, text);
}

// ---- requests -------------------------------------------------------------

// entry "index" of the listing now on the disk, with that listing's path
static bool listed(const ls_platform_t *p, uint16_t index, char *path,
                   uint8_t *flags, char *name) {
  uint8_t b[SECTOR];
  if(!p->read(LP_REPLY_SECTOR, b) || memcmp(b, LP_REPLY_MAGIC, 4)) return false;
  int count = b[6] | b[7] << 8;
  // after a failed launch the reply holds the message, the entries remain
  if(index >= LP_MAX_ENTRIES || (b[5] == LP_LISTING && index >= count)) return false;
  memcpy(path, b + LP_PATH_AT, LP_PATH_SIZE);
  path[LP_PATH_SIZE - 1] = 0;
  if(!p->read(LP_ENTRY_SECTOR + index / (SECTOR / LP_ENTRY_SIZE), b)) return false;
  const uint8_t *e = b + (index % (SECTOR / LP_ENTRY_SIZE)) * LP_ENTRY_SIZE;
  *flags = e[0];
  memcpy(name, e + 4, LP_NAME_SIZE);
  name[LP_NAME_SIZE - 1] = 0;
  return name[0] != 0;
}

// ---- the status bar -------------------------------------------------------

static uint8_t status_written[LP_STATUS_NAME + LP_NETWORK_SIZE];

// writes the status sector if what it says has changed
static void tell_status(const ls_platform_t *p) {
  if(!p->status) return;
  static ls_status_t s;
  static uint8_t b[SECTOR];
  memset(&s, 0, sizeof(s));
  p->status(&s);
  memset(b, 0, sizeof(b));
  memcpy(b, LP_STATUS_MAGIC, 4);
  b[4] = (uint8_t)((s.network ? LP_STATUS_NETWORK : 0) |
                   (s.server > 0 ? LP_STATUS_SERVER : 0) |
                   (s.server < 0 ? LP_STATUS_NOSERVER : 0));
  b[LP_STATUS_UPDATE] = (uint8_t)s.update;
  if(s.network) {
    snprintf((char*)b + LP_STATUS_ADDRESS, LP_ADDRESS_SIZE, "%.15s", s.address);
    snprintf((char*)b + LP_STATUS_NAME, LP_NETWORK_SIZE, "%.32s", s.name);
  }
  if(memcmp(b, status_written, sizeof(status_written)) &&
     p->write(LP_STATUS_SECTOR, b))
    memcpy(status_written, b, sizeof(status_written));
}

void ls_start(const ls_platform_t *p) {
  uint8_t b[SECTOR];
  memset(b, 0, sizeof(b));
  memcpy(b, LP_FILE_MAGIC, sizeof(LP_FILE_MAGIC) - 1);
  p->write(0, b);
  memset(b, 0, sizeof(b));
  p->write(LP_REQUEST_SECTOR, b);
  p->write(LP_REPLY_SECTOR, b);
  p->write(LP_STATUS_SECTOR, b);        // nothing left from last time
  p->write(LP_IDENT_SECTOR, b);
  memset(status_written, 0, sizeof(status_written));
  last_sequence = 0;
  // nor in memory: this may follow an earlier run of the menu without a
  // restart, whose last request would count as this one's
  last_type = 0;
  wanted.valid = false;
  launching.p = NULL;
}

static uint8_t board_id[LP_BOARD_BYTES];
static uint32_t menu_spare;
uint32_t ls_menu_spare(void) { return menu_spare; }

const uint8_t *ls_board_id(void) {
  return board_id;
}

bool ls_showing_list(void) {
  return last_type == LP_LIST;
}

static uint32_t get32(const uint8_t *from) {
  return from[0] | (uint32_t)from[1] << 8 | (uint32_t)from[2] << 16 |
         (uint32_t)from[3] << 24;
}

int ls_ident(const ls_platform_t *p, uint32_t *build, uint32_t *crc, uint32_t *head) {
  uint8_t b[SECTOR];
  if(!p->read(LP_IDENT_SECTOR, b)) return 0;
  if(!memcmp(b, LP_IDENT_READING, 4)) return 1;
  if(memcmp(b, LP_IDENT_MAGIC, 4)) return 0;
  *build = get32(b + LP_IDENT_BUILD);
  *crc = get32(b + LP_IDENT_CRC);
  *head = get32(b + LP_IDENT_HEAD);
  return 2;
}

int ls_update_mode(const ls_platform_t *p) {
  uint8_t b[SECTOR];
  // a setting that cannot be read is no leave to write
  if(!p->read(LP_SETTINGS_SECTOR, b)) return LP_MODE_OFF;
  if(memcmp(b, "TLS1", 4)) return LP_MODE_UNSET;
  uint8_t mode = b[LP_SETTINGS_UPDATE];
  return !mode ? LP_MODE_UNSET : mode <= LP_MODE_OFF ? mode : LP_MODE_OFF;
}

bool ls_server_names(const ls_platform_t *p, const char *path, ls_item_t item,
                     void *context) {
  static listing_t l;
  memset(&l, 0, sizeof(l));
  l.item = item;
  l.item_context = context;
  return p->server_get(path, server_data, &l);
}

bool ls_url_part(char *to, size_t size, const char *name) {
  return encode(to, size, name, false);
}

bool ls_request_waiting(const ls_platform_t *p) {
  static uint8_t b[SECTOR];
  if(!p->read(LP_REQUEST_SECTOR, b) || memcmp(b, LP_REQUEST_MAGIC, 4)) return false;
  return b[4] && b[4] != last_sequence;
}

uint8_t ls_sequence(void) { return last_sequence; }

void ls_poll(const ls_platform_t *p) {
  uint8_t b[SECTOR];
  tell_status(p);
  if(!p->read(LP_REQUEST_SECTOR, b) || memcmp(b, LP_REQUEST_MAGIC, 4)) return;
  uint8_t sequence = b[4], type = b[5];
  uint16_t index = (uint16_t)(b[6] | b[7] << 8);
  uint8_t which = b[LP_NEED_AT];
  uint32_t piece = (uint32_t)(b[LP_PIECE_AT] | b[LP_PIECE_AT + 1] << 8);
  if(!sequence || sequence == last_sequence) return;
  last_sequence = sequence;
  // an answer to an offer is not a request: what the menu last asked for stands
  if(type == LP_UPDATE) {
    if(index == LP_NO_INDEX && p->update) p->update(b[LP_ACTION_AT]);
    return;
  }
  last_type = type;
  if(type == LP_PAGE) {
    memcpy(board_id, b + LP_BOARD_AT, LP_BOARD_BYTES);
    const uint8_t *s = b + LP_SPARE_AT;
    menu_spare = s[0] | (uint32_t)s[1] << 8 | (uint32_t)s[2] << 16 | (uint32_t)s[3] << 24;
  }

  // static: only the launcher task calls this, and its stack is needed for
  // the downloads below
  static char path[LP_PATH_SIZE], name[LP_NAME_SIZE], child[LP_PATH_SIZE];
  static char prefix[3 * LP_PATH_SIZE], payload[3 * LP_NAME_SIZE];
  uint8_t flags = 0;
  if(index == LP_NO_INDEX) {
    memcpy(path, b + LP_PATH_AT, LP_PATH_SIZE);
    path[LP_PATH_SIZE - 1] = 0;
    if(type == LP_LIST) list_folder(p, sequence, path);
    if(type == LP_PAGE) send_page(p, sequence, which, b[LP_ACTION_AT]);
    return;
  }
  if(!listed(p, index, path, &flags, name)) {
    reply(p, sequence, LP_FAILED, 0, 0, "", "THAT ENTRY IS NO LONGER LISTED");
    return;
  }
  if(type == LP_LIST && (flags & LP_DIR)) {
    int n = path[0] ? snprintf(child, sizeof(child), "%s/%s", path, name)
                    : snprintf(child, sizeof(child), "%s/disk", name);
    if(n < 0 || n >= (int)sizeof(child))
      reply(p, sequence, LP_FAILED, 0, 0, path, "THE FOLDER'S NAME IS TOO LONG");
    else
      list_folder(p, sequence, child);
  } else if(type == LP_PIECE && !(flags & LP_DIR)) {
    send_piece(p, sequence, path, which, piece);
  } else if(type == LP_LAUNCH && !(flags & LP_DIR)) {
    // the entries stay on the disk, so another can be chosen after a failure
    reply(p, sequence, LP_BUSY, 0, 0, path, "CHECKING WHAT IS NEEDED");
    uint32_t needs[3];
    static char file[LP_MESSAGE_SIZE];
    const char *trouble = "";
    int found = prepare(p, path, which, needs, file, &trouble);
    if(found) {
      if(found > 0)
        reply_with(p, sequence, LP_NEEDS, 0, 0, path, file, needs);
      else
        reply(p, sequence, LP_FAILED, 0, 0, path, trouble);
      return;
    }
    reply(p, sequence, LP_LAUNCHING, 0, 0, path,
          (flags & LP_ON_CARD) ? "STARTING FROM THE CARD" : "DOWNLOADING");
    const char *why = "THE NAME IS TOO LONG";
    if(encode(prefix, sizeof(prefix), path, true) &&
       encode(payload, sizeof(payload), name, false)) {
      launching.p = p;
      launching.path = path;
      launching.sequence = sequence;
      launching.percent = -1;
      why = p->launch(prefix, payload);
      launching.p = NULL;
    }
    // no reason given: the system is being changed, and this menu with it
    if(why) reply(p, sequence, LP_FAILED, 0, 0, path, why);
  }
}
