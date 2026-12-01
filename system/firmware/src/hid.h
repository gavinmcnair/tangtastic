/* hid.h */

#ifndef _HID_H
#define _HID_H

#include <stdbool.h>
#include "hidparser.h"

struct hid_kbd_state_S {
  unsigned char last_report[8];
  uint8_t modifiers;
  uint8_t keys[32];
  // tracks only what was actually sent to the core as a real PS2
  // "make" (and not yet broken) - NOT the same as modifiers/keys
  // above, which reflect raw HID report state even for a key/modifier
  // pressed while the OSD is open or the configured hotkey, neither
  // of which ever gets forwarded as a PS2 make. kbd_release_all()
  // uses this, not modifiers/keys, so it can't emit an unmatched
  // break for something the core was never told was pressed.
  uint8_t ps2_modifiers;
  uint8_t ps2_keys[32];
};

struct hid_mouse_state_S {
};

// sentinel returned by hid_allocate_joystick() when all 8 bitmap
// slots are already taken - callers must not register this report as
// a joystick (js_index gets sent to the core over SPI as a real
// device index, and 0xff is out of range for it)
#define HID_JOYSTICK_NONE 0xff

struct hid_joystick_state_S {
  unsigned char last_state;
  unsigned char js_index;
  int last_state_x;
  int last_state_y;
  unsigned char last_state_btn_extra;
};

struct hid_consumer_state_S {
  uint32_t last_state;
};

typedef union {
  struct hid_kbd_state_S kbd;
  struct hid_mouse_state_S mouse;
  struct hid_joystick_state_S joystick;  
  struct hid_consumer_state_S consumer;  
} hid_state_t;

void hid_parse(const hid_report_t *report, hid_state_t *state, uint8_t const* data, uint16_t len);

void kbd_parse_usage_state(struct hid_kbd_state_S *state, uint8_t modifiers,
                           const uint8_t keys[32]);
// Force-releases every modifier/key currently held in *state* as real
// PS2 break codes, regardless of whether the OSD is open. Use this
// (not kbd_parse_usage_state(state, 0, ...)) when a keyboard
// disconnects: kbd_parse_usage_state() routes "releases" to menu
// navigation instead of PS2 output while the OSD is visible, which
// would leave a genuinely-held key stuck on the emulated core side.
void kbd_release_all(struct hid_kbd_state_S *state);
void kbd_parse(const hid_report_t *report, struct hid_kbd_state_S *state, const unsigned char *buffer, int nbytes);
void mouse_parse(const hid_report_t *report, struct hid_mouse_state_S *state, const unsigned char *buffer, int nbytes);
void mouse_release(void);
void joystick_parse(const hid_report_t *report, struct hid_joystick_state_S *state, const unsigned char *buffer, int nbytes);

void hid_handle_event(void);

uint8_t hid_allocate_joystick(void);
void hid_release_joystick(uint8_t idx);

// a gamepad's Select button, down or up; held for five seconds it goes back to
// the Tang Loader
void hid_loader_button(uint8_t index, bool down);

// the end of a core session
void hid_session_reset(void);
void hid_state_reset(const hid_report_t *report, hid_state_t *state);

#endif // _HID_H
