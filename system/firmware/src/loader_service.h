// The Pico's side of loader_proto.h: lists folders from the web server and the
// card, and starts what the loader chooses. Everything about the machine comes
// in through ls_platform_t, so the same code runs on the Mac
// (loader/fw/test_menu.c).
#ifndef LOADER_SERVICE_H
#define LOADER_SERVICE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "loader_proto.h"

typedef void (*ls_item_t)(void *context, const char *name);
typedef void (*ls_data_t)(void *context, const uint8_t *data, int length);
// a line of a settings page: LP_LINE_TEXT, _ACTION or _HOLD, with its action
typedef void (*ls_line_t)(void *context, uint8_t kind, uint8_t action,
                          const char *text);

// what the status bar shows
typedef struct {
  bool network;
  int server;           // 0 not yet tried, 1 answered, -1 did not
  char address[16], name[33];
  int update;           // LP_OFFER_...
} ls_status_t;

typedef struct {
  // sectors of the menu disk; false on failure
  bool (*read)(uint32_t sector, uint8_t *buffer);
  bool (*write)(uint32_t sector, const uint8_t *buffer);
  // the server's page for an encoded folder path ("" or ending '/'), in
  // pieces of any size; false if all of it could not be fetched
  bool (*server_get)(const char *path, ls_data_t data, void *context);
  // every file name in the card's library folder
  void (*card_list)(ls_item_t item, void *context);
  // starts the file "payload" of the folder "prefix" (both URL encoded). On
  // failure returns the reason. NULL: the change of system is under way (where
  // it restarts the machine, this does not return at all).
  const char *(*launch)(const char *prefix, const char *payload);
  // the card's copies of files wanted in the flash: every name; replace one
  // with the server's file; read part of one (bytes read, below zero if it
  // cannot be)
  void (*need_list)(ls_item_t item, void *context);
  bool (*need_fetch)(const char *path, const char *name);
  int (*need_read)(const char *name, uint32_t offset, uint8_t *to, int length);
  // a page of the loader's settings (LP_PAGE_...): does "action" first (0:
  // none), gives its lines and returns its title, or NULL if it has no such
  // page. page_done follows once the page has been sent, for whatever must
  // wait for that; it may be left out.
  const char *(*page)(uint8_t page, uint8_t action, ls_line_t line, void *context);
  void (*page_done)(uint8_t page, uint8_t action);
  // the state of things, into a cleared structure; may be left out
  void (*status)(ls_status_t *status);
  // the menu's answer to an offer, LP_UPDATE_...; may be left out
  void (*update)(uint8_t action);
  void *(*allocate)(size_t size);
  void (*release)(void *memory);
} ls_platform_t;

// every file name in a server folder (path as for server_get), as the listing
// gives them, decoded; false if all of it could not be fetched
bool ls_server_names(const ls_platform_t *platform, const char *path,
                     ls_item_t item, void *context);
// a name as part of a URL; false if it does not fit
bool ls_url_part(char *to, size_t size, const char *name);
// the menu has asked for something not yet answered
bool ls_request_waiting(const ls_platform_t *platform);
// the latest request's number: it changes with each
uint8_t ls_sequence(void);

// at the loader core's start, before it can write a request
void ls_start(const ls_platform_t *platform);
// call often: answers a new request, if there is one
void ls_poll(const ls_platform_t *platform);
// the latest request was for a folder's list (not a page, a launch, ...)
bool ls_showing_list(void);
// the menu board's flash, as its last page request told it: LP_BOARD_BYTES
const uint8_t *ls_board_id(void);
uint32_t ls_menu_spare(void);        // 0: the menu has not said
// what the running menu has read in the flash (LP_IDENT_SECTOR): 0 nothing
// said, 1 it is reading, 2 the numbers are given
int ls_ident(const ls_platform_t *platform, uint32_t *build, uint32_t *crc,
             uint32_t *head);
// the setting for updating the menu in the flash, LP_MODE_...
int ls_update_mode(const ls_platform_t *platform);

// While a launch is running (and so inside ls_poll): says how far the download
// of "what" has got, in the reply the menu is watching. A menu gives up on a
// reply that stays the same for a minute, which a large game does not.
void ls_progress(const char *what, uint32_t done, uint32_t total);

#endif
