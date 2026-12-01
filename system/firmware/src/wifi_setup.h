/*
  wifi_setup.h

  Choosing a Wi-Fi network and typing its password, shown as lines of the
  loader's "Board and network" settings page: each choice is an action the menu
  sends back. Works with a pad (characters picked from a list) or by typing on a
  keyboard. No platform code: the radio and the card come in through
  ws_platform_t, so system/tests/wifi runs it on the Mac.
*/
#ifndef WIFI_SETUP_H
#define WIFI_SETUP_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "loader_service.h"   // ls_line_t

#define WS_NETWORKS     20
#define WS_SSID         33      // 32 and the end
#define WS_PASS         64      // a WPA key has at most 63

// the actions offered on the page above: choosing, and for what is chosen
#define WS_OPEN         10
#define WS_DISCONNECT   16      // leave until asked, or until a restart
#define WS_RECONNECT    17
#define WS_FORGET       18      // held: never joined again unless chosen

typedef struct {
  void (*scan_start)(void);             // results come through ws_found()
  bool (*scanning)(void);
  void (*connect_start)(const char *ssid, const char *pass);
  int (*connect_state)(void);           // 0 still trying, 1 joined, -1 not
  bool (*save)(const char *ssid, const char *pass);     // for the next start
  uint32_t (*now_ms)(void);
  bool (*connected)(void);              // joined over Wi-Fi, with an address
  bool (*off)(void);                    // disconnected by the user
  void (*disconnect)(void);
  void (*rejoin_start)(void);           // the known networks; connect_state() says
  bool (*known)(char *ssid);            // joined now, or last (WS_SSID bytes)
  bool (*forget)(const char *ssid);     // false: the card could not be written
} ws_platform_t;

void ws_init(const ws_platform_t *platform);
// the menu that showed the page is gone: closed, nothing typed
void ws_reset(void);
// a network the scan has seen; the name need not end with a zero
void ws_found(const uint8_t *name, int length, int strength);
// The page: does "action" (0: just look), then writes its lines. False when the
// setup is not open, so the caller shows its own page.
bool ws_page(ls_line_t line, void *context, uint8_t action);
// true while the password is being asked for and the page is on the screen:
// printable keys then belong here and not to the core
bool ws_typing(void);
void ws_type(char c);
void ws_erase(void);
void ws_enter(void);     // the Enter key: connect
// Before a network is tried the old one must be gone, or the radio still says
// "joined" and any key, right or wrong, looks accepted (seen on the board, 1 Dec).
// "leave" asks to disconnect, "gone" says that the radio has taken it in, "drop"
// forgets the address; "wait_ms" sleeps.
typedef struct {
  void (*leave)(void);
  bool (*gone)(void);
  void (*drop)(void);
  void (*wait_ms)(int ms);
} ws_radio_t;
#define WS_LEAVE_MS     2000    // the longest it waits to be gone
#define WS_SETTLE_MS    500     // and then, for what is still on its way
void ws_leave(const ws_radio_t *radio);

// the choices of the page above: choose, disconnect or connect again, forget
void ws_choices(ls_line_t line, void *context);

// the card's config.ini with its [wifi] section replaced; false if "to" is too small
bool ws_config_text(const char *old, const char *ssid, const char *pass,
                    char *to, size_t size);
// the network config.ini names (WS_SSID bytes); false when it names none
bool ws_config_ssid(const char *text, char *ssid);
// config.ini without its [wifi] section, if that names "ssid", else as it is
bool ws_config_without(const char *old, const char *ssid, char *to, size_t size);
// the forgotten networks, a name a line
bool ws_listed(const char *list, const char *ssid);
bool ws_list_change(const char *old, const char *ssid, bool add,
                    char *to, size_t size);

#endif // WIFI_SETUP_H
