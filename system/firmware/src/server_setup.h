/*
  server_setup.h

  The server the box fetches from: its address, user name and password, changed
  on the loader's "Network" page with the on-screen keyboard or a real one, and
  kept in server.ini on the SD card:

      url=https://games.example.com/
      user=tang
      pass=...

  No platform code: the card and the network come in through ss_platform_t, so
  system/tests/server runs it on the Mac.
*/
#ifndef SERVER_SETUP_H
#define SERVER_SETUP_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "loader_service.h"   // ls_line_t

#define SS_URL      160       // the address and its end: http://.../
#define SS_USER     48
#define SS_PASS     64
#define SS_FILE     320       // all of server.ini

// the actions: SS_OPEN is offered on the page above
#define SS_OPEN     30
#define SS_ADDRESS  31
#define SS_USERNAME 32
#define SS_PASSWORD 33
#define SS_TEST     34
#define SS_BUILT_IN 35        // held
#define SS_CLOSE    36
#define SS_SAVE     37
#define SS_CANCEL   38
#define SS_ENTRY    39        // the line being typed

typedef struct {
  bool (*save)(const char *text);     // server.ini; false: not written
  void (*apply)(void);                // the address or the login has changed
  const char *(*test)(void);          // NULL: it answers; else why not
  uint32_t (*now_ms)(void);
} ss_platform_t;

void ss_init(const ss_platform_t *platform, const char *built_in_url);
// server.ini as it is on the card ("" when there is none)
void ss_load(const char *text);

const char *ss_url(void);             // ends with '/'
const char *ss_user(void);
const char *ss_password(void);

// What was typed as an address, made whole: "https://" when no way is named, a
// '/' at the end. NULL, or why it will not do.
const char *ss_address(const char *typed, char *url, size_t size);

// The page: does "action" (0: just look), then writes its lines. False when
// the setup is not open, so the caller shows its own page.
bool ss_page(ls_line_t line, void *context, uint8_t action);
// true while a line is being typed and the page is on the screen: printable
// keys and Enter then belong here
bool ss_typing(void);
void ss_type(char c);
void ss_enter(void);

#endif // SERVER_SETUP_H
