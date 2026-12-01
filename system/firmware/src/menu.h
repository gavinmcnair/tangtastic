#ifndef MENU_H
#define MENU_H

#include "osd.h"
#include "sdc.h"
#include "mcu_hw.h"
#ifdef ENABLE_CORE_STORE
#include "core_switch.h"
#include "menu_update.h"
// Which menu runs, for the menu kept in the FPGA's flash (menu_update.h): said
// by whoever loads a core.
void menu_note_load(mu_source_t source, const char *key);
void menu_note_request(const sw_request_t *request, bool from_server);
// the flash's menu did not start
void menu_note_flash_failed(void);
// the write of the flash (SW_WRITE_MENU) has ended
void menu_flash_written(const sw_request_t *request, mf_result_t result);
#endif

#define MENU_EVENT_NONE          0  // just redraws the menu

#define MENU_EVENT_UP            1  // key events
#define MENU_EVENT_DOWN          2
#define MENU_EVENT_LEFT          3
#define MENU_EVENT_RIGHT         4
#define MENU_EVENT_SELECT        5
#define MENU_EVENT_PGUP          6
#define MENU_EVENT_PGDOWN        7
#define MENU_EVENT_BACK          8
#define MENU_EVENT_KEY_RELEASE   9

#define MENU_EVENT_TOGGLE       10

// The system menu may want to deal with
// the USB mass storage once it's mounted
#define MENU_EVENT_USB_MOUNTED  11
#define MENU_EVENT_USB_UMOUNTED 12

#define MENU_EVENT_SYSTEM       13

#define MENU_EVENT_BLUETOOTH_CONNECTED  14
#define MENU_EVENT_BLUETOOTH_DISCONNECTED  15
#define MENU_EVENT_BLUETOOTH_SCAN  16
#define MENU_EVENT_BLUETOOTH_PIN_CODE_REQUEST 17
#define MENU_EVENT_NETWORK_GOT_IP       18
#define MENU_EVENT_NETWORK_DISCONNECTED 19
#define MENU_EVENT_LOADER               20  // Start held: back to the Tang Loader
#define MENU_EVENT_TROUBLE              21  // Shift+F11: straight to Troubleshooting
#define MENU_EVENT_BENCH_LOAD           100  // network "BENCH n": timed test load

#define MENU_EVENT_KEY_LATIN1    256  // 256..511

typedef struct menu_variable {
  char id;
  int value;
  struct menu_variable *next;
} menu_variable_t;

extern TaskHandle_t menu_handle;

void menu_init(void);
// a timed download to a scratch file (command port "DLTEST")
bool menu_download_test(const char *url);
#include "core_switch.h"
#ifdef ENABLE_CORE_SWITCH
// the end of a core session (session.c)
void menu_session_close(void);
// the staged load that a restart would carry out
void menu_staged_arm(const sw_request_t *request);
void menu_staged_disarm(void);
#endif

// the loader core (loader/ in the project) is the menu; it asks for folders
// and games through the file in its drive A (loader_proto.h)
bool menu_loader_core(void);
// loads a core staged just before the restart; true if it has taken over
bool menu_staged_load(void);
void menu_loader_prepare(void);   // before that file is mounted
// makes a /sd/_pending_drive<n>.txt harmless and removes it
void menu_discard_pending(const char *path);
menu_variable_t *menu_get_variables(void);
void menu_set_value(unsigned char id, int8_t value);
void menu_do(int);
void menu_notify(unsigned long msg);
void menu_notify_ip(const char *ipaddr);
void menu_notify_network_disconnected(void);
void menu_joystick_state(unsigned char state);
void menu_button_state(unsigned char state);
void menu_run_current_image_action(void);
#ifdef MENU_MUSIC
// the menu music's table and fetching, a line at a time from 0; false: no more
bool menu_music_report(int index, char *line, int bytes);
// before a file of the card is written, replaced or removed (any path; only the
// music folder's matter; not with the card locked), and after
void menu_music_card_changing(const char *path);
void menu_music_card_changed(const char *path);
#endif

// the server's address and login, from the card (server_setup.h)
void menu_server_load(void);

#endif // MENU_H
