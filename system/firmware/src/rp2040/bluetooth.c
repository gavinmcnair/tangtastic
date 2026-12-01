/*
  bluetooth.c

  Raspberry Pi Pico specific bluetooth HID driver for MiSTle

  We are running RTOS in single core mode. The pico btstack uses flash
  to store known bluetooth keys. Thus 
     PICO_FLASH_ASSUME_CORE1_SAFE
  has to be set in CMakeList.txt to make sure the flash wrapper know that
  the second core #1 is unused and that the flash routines can ignore the
  second core.
     
  Based on:
  https://github.com/bluekitchen/btstack/tree/master/example/spp_streamer_client.c
  https://github.com/bluekitchen/btstack/tree/master/example/hid_host_demo.c
*/

//  /opt/pico-sdk/src/rp2_common/pico_btstack/btstack_flash_bank.c
// flash_safe_execute -> PICO_ERROR_NOT_PERMITTED

#include <strings.h>
#include "../debug.h"
#include "../menu.h"
#include "../mcu_hw.h"
#include "../hid.h"
#include "../hidparser.h"
#include "../bluetooth.h"
#include "../loader_proto.h"

#include "FreeRTOS.h"
#include "task.h"
#include "btstack_config.h"
#include <btstack.h>

// #define  ENABLE_BTSTACK_LOGGING

#define MAX_ATTRIBUTE_VALUE_SIZE 1536   // every device's description together

#define MAX_BT_HID_DEVICES  4   // MAX_NR_HID_HOST_CONNECTIONS
// Low Energy pads (Xbox, Stadia): their descriptions, kept by the stack
#define MAX_LE_DESCRIPTOR_SIZE 2048
#define MAX_BT_HID_REPORTS  4  // up to four different resports per device supported

// a pad's analogue trigger: where it is in the report, and whether it counts as
// pressed
struct bt_trigger {
  uint16_t bit;
  uint8_t size, held;
};

typedef enum {
    DEV_UNUSED,
    DEV_DETECTED,
    DEV_CONNECTING
} bt_device_state_t;

static struct bt_hid_device_S {
  bt_device_state_t dev_state;
  bd_addr_t bd_addr;
  uint16_t hid_host_cid;
  uint8_t open;                 // the connection is up
  // a Low Energy device (HID over GATT): another link, another client
  uint8_t le, le_type;          // le_type: what kind of address it has
  uint8_t le_reading;           // its description is being asked for
  int8_t bond;                  // which stored pairing, -1: not known
  struct bt_trigger trigger[2]; // left and right, of the first report
  hci_con_handle_t handle;      // the link, once up
  uint16_t hids_cid;
  char name[32];
  hid_state_t state[MAX_BT_HID_REPORTS];
  hid_report_t rep[MAX_BT_HID_REPORTS];  
} bt_hid_device[MAX_BT_HID_DEVICES];

// 8BitDo's SF30 and SN30 pads number their buttons their own way over
// Bluetooth: the shoulders are 6 and 7, Select and Start 10 and 11. Buttons are
// otherwise taken by number (joystick_parse), so move them to where Select,
// Start and the shoulders are looked for. The first two, A and B, stay.
static void bt_arrange_buttons(const char *name, hid_report_t *rep) {
  static const uint8_t from[12] = {0, 1, 4, 3, 6, 7, 10, 11, 8, 9, 13, 14};
  // "DEVICE xx:yy" stands in until the real name has arrived
  if(rep->type != REPORT_TYPE_JOYSTICK || rep->map_checked ||
     !name[0] || !strncmp(name, "DEVICE ", 7)) return;
  rep->map_checked = 1;     // once: a new description clears it
  if(strncasecmp(name, "8bitdo", 6) || (!strstr(name, "F30") && !strstr(name, "N30")))
    return;
  __typeof__(rep->joystick_mouse.button[0]) was[15];
  memcpy(was, rep->joystick_mouse.button, sizeof(was));
  for(int i = 0; i < 12; i++) rep->joystick_mouse.button[i] = was[from[i]];
}

// A Low Energy pad numbers its buttons as Android does (1 A, 2 B, 4 X, 5 Y, 7 and
// 8 the shoulders, 11 Select, 12 Start, 14 and 15 the sticks) but may put them in
// its report in any order: Stadia's go backwards. The parser takes buttons by
// position, so the description is read here for where each number sits.
//
// Their lower triggers are analogue (the simulation page's Brake, left, and
// Accelerator, right). With trigger given, those are found too, and places 8 and
// 9 are looked for in a byte that bt_press_triggers adds after the report.
static void bt_order_buttons(const uint8_t *d, uint16_t length, hid_report_t *rep,
                             struct bt_trigger *trigger) {
  static const uint8_t want[12] = { 1, 2, 5, 4, 7, 8, 11, 12, 9, 10, 14, 15 };
  uint8_t place[16] = { 0 };    // position + 1 of each number, 0: not there
  uint8_t usage[32];
  unsigned usages = 0, low = 0, high = 0, ranged = 0;
  unsigned page = 0, count = 0, id = 0, position = 0, highest = 0;
  unsigned size = 0, bit = 0;
  struct bt_trigger found[2] = { { 0 }, { 0 } };
  for(unsigned at = 0; at < length; ) {
    uint8_t item = d[at];
    unsigned n = (item & 3) == 3 ? 4 : item & 3;
    if(item == 0xfe || at + 1 + n > length) break;      // long items: none in use
    uint32_t value = 0;
    for(unsigned i = 0; i < n; i++) value |= (uint32_t)d[at + 1 + i] << (8 * i);
    at += 1 + n;
    switch(item & 0xfc) {
    case 0x04: page = value; break;
    case 0x74: size = value; break;
    case 0x94: count = value; break;
    case 0x84: id = value; break;
    case 0x08: if(usages < sizeof(usage)) usage[usages++] = value; break;
    case 0x18: low = value; ranged = 1; break;
    case 0x28: high = value; break;
    case 0x80:                  // input
      if(rep->report_id_present && id != rep->report_id) {
        usages = ranged = low = high = 0;
        break;
      }
      for(unsigned i = 0; page == 2 && !(value & 1) && i < count && i < usages; i++)
        if((usage[i] == 0xc5 || usage[i] == 0xc4) && size >= 4 && size <= 16) {
          found[usage[i] == 0xc4].bit = bit + i * size;
          found[usage[i] == 0xc4].size = size;
        }
      bit += size * count;
      if(page == 9 && !(value & 1))
        for(unsigned i = 0; i < count && position < 32; i++, position++) {
          unsigned number = i < usages ? usage[i] :
            ranged && low + i - usages <= high ? low + i - usages : 0;
          if(number >= 1 && number <= 16) place[number - 1] = position + 1;
          if(number > highest) highest = number;
        }
      // every main item ends the list of usages
      // fall through
    case 0x90: case 0xb0: case 0xa0: case 0xc0:
      usages = ranged = low = high = 0;
      break;
    }
  }
  if(highest < 12) return;      // a simpler pad: as it comes
  __typeof__(rep->joystick_mouse.button[0]) was[32];
  memcpy(was, rep->joystick_mouse.button, sizeof(was));
  for(int i = 0; i < 12; i++) {
    if(place[want[i] - 1]) rep->joystick_mouse.button[i] = was[place[want[i] - 1] - 1];
    else rep->joystick_mouse.button[i].bitmask = 0;     // it has no such button
  }
  for(int k = 0; trigger && k < 2; k++) {
    trigger[k] = found[k];
    if(!found[k].size) continue;
    rep->joystick_mouse.button[8 + k].byte_offset = rep->report_size;
    rep->joystick_mouse.button[8 + k].bitmask = 1 << k;
  }
}

// The byte that follows a report: which triggers are pressed. Pressed from a
// quarter of the way, released under an eighth, so that one resting near either
// point does not chatter.
static uint8_t bt_press_triggers(struct bt_trigger *trigger, const uint8_t *report) {
  uint8_t pressed = 0;
  for(int k = 0; k < 2; k++) {
    if(!trigger[k].size) continue;
    unsigned value = 0, most = (1u << trigger[k].size) - 1;
    for(unsigned i = 0; i < trigger[k].size; i++) {
      unsigned at = trigger[k].bit + i;
      value |= (unsigned)((report[at / 8] >> (at & 7)) & 1) << i;
    }
    trigger[k].held = trigger[k].held ? value * 8 >= most : value * 4 >= most;
    pressed |= trigger[k].held << k;
  }
  return pressed;
}

// SDP
static uint8_t hid_descriptor_storage[MAX_ATTRIBUTE_VALUE_SIZE];
static uint8_t le_descriptor_storage[MAX_LE_DESCRIPTOR_SIZE];

//static hid_protocol_mode_t hid_host_report_mode = HID_PROTOCOL_MODE_REPORT_WITH_FALLBACK_TO_BOOT;
static hid_protocol_mode_t hid_host_report_mode = HID_PROTOCOL_MODE_REPORT;

static btstack_packet_callback_registration_t hci_event_callback_registration;
static btstack_packet_callback_registration_t le_security_registration;

// ---- pairing and connecting, as the loader's Bluetooth page shows it -------
//
// A device may be switched on or off at any time. One that has been paired
// before connects by itself and is let in; a new one is only let in while the
// page is searching. Nothing is shown anywhere but on the loader's page.
// Everything that touches the stack runs in the stack's own context; the page
// (built in the loader's task) only reads.

#define BT_SEARCH_MS    16000   // a search that never reports back ends here
#define BT_CONNECT_MS   20000   // a connection that never answers is dropped
#define BT_NAME         32
#define MAX_BT_SEEN     8

static struct {                 // what the current search has found
  bd_addr_t addr;
  uint32_t cod;
  uint8_t le, le_type;
  char name[BT_NAME];
} bt_seen[MAX_BT_SEEN];
static int bt_seen_count;

static enum { BT_IDLE, BT_SEARCHING, BT_CONNECTING, BT_CONNECTED, BT_NOTHING,
              BT_FAILED } bt_phase;
static char bt_phase_name[BT_NAME];     // whom the phase is about
static uint8_t bt_failure;
static uint8_t bt_pin;                  // a keyboard wants its code typed
static int bt_remembered;               // paired devices kept in the Pico
static btstack_timer_source_t bt_timer;

static void bt_connect_found(void);
static void bt_le_rest(void);
static void bt_le_connect(struct bt_hid_device_S *dev);
static int bt_le_bonds(void);
static void bt_le_forget(struct bt_hid_device_S *dev);
static void bt_le_forget_all(void);
static void bt_le_init(void);
static void bt_le_power_off(void);
static void bt_le_hci(uint8_t *packet);
static bd_addr_t le_stale;      // paired here, but it has forgotten: left alone

// the steps of the latest connection, for the page: there is no other way to
// see where one stops
#define BT_STEPS 9
static char bt_step[BT_STEPS][34];
static int bt_steps;

static void bt_stepped(const char *what, int code) {
  if(bt_steps == BT_STEPS) {
    memmove(bt_step[0], bt_step[1], sizeof(bt_step[0]) * (BT_STEPS - 1));
    bt_steps--;
  }
  if(code < 0) snprintf(bt_step[bt_steps++], sizeof(bt_step[0]), "%s", what);
  else snprintf(bt_step[bt_steps++], sizeof(bt_step[0]), "%s %02X", what, code);
}

// the radio's own account of a connection and its pairing
static void bt_follow(const uint8_t *packet) {
  switch(hci_event_packet_get_type(packet)) {
  case HCI_EVENT_CONNECTION_REQUEST:        bt_stepped("DEVICE CALLS", -1); break;
  case HCI_EVENT_CONNECTION_COMPLETE:       bt_stepped("LINK", packet[2]); break;
  case HCI_EVENT_DISCONNECTION_COMPLETE:    bt_stepped("LINK CLOSED, REASON", packet[5]); break;
  case HCI_EVENT_AUTHENTICATION_COMPLETE_EVENT: bt_stepped("AUTHENTICATION", packet[2]); break;
  case HCI_EVENT_LINK_KEY_REQUEST:          bt_stepped("STORED KEY ASKED FOR", -1); break;
  case HCI_EVENT_LINK_KEY_NOTIFICATION:     bt_stepped("NEW KEY MADE", -1); break;
  case HCI_EVENT_IO_CAPABILITY_REQUEST:     bt_stepped("PAIRING STARTS", -1); break;
  case HCI_EVENT_SIMPLE_PAIRING_COMPLETE:   bt_stepped("PAIRING", packet[2]); break;
  case HCI_EVENT_ENCRYPTION_CHANGE:         bt_stepped("ENCRYPTION", packet[2]); break;
  default: break;
  }
}

// a keyboard can type a code; a pad that asks for one expects 0000
static bool bt_is_keyboard(bd_addr_t addr) {
  for(int i=0;i<bt_seen_count;i++)
    if(!memcmp(bt_seen[i].addr, addr, 6)) return (bt_seen[i].cod & 0x40) != 0;
  return false;
}

static void bt_count_remembered(void) {
  btstack_link_key_iterator_t it;
  bd_addr_t addr;
  link_key_t key;
  link_key_type_t type;
  int n = 0;
  if(gap_link_key_iterator_init(&it)) {
    while(gap_link_key_iterator_get_next(&it, addr, key, &type)) n++;
    gap_link_key_iterator_done(&it);
  }
  bt_remembered = n + bt_le_bonds();
}

static bool bt_paired_before(bd_addr_t addr) {
  link_key_t key;
  link_key_type_t type;
  return gap_get_link_key_for_bd_addr(addr, key, &type);
}

static const char *bt_name_of(bd_addr_t addr) {
  for(int i=0;i<bt_seen_count;i++)
    if(!memcmp(bt_seen[i].addr, addr, 6)) return bt_seen[i].name;
  return "";
}

static struct bt_hid_device_S *get_dev_by_addr(bd_addr_t addr) {
  for(int i=0;i<MAX_BT_HID_DEVICES;i++)
    if(bt_hid_device[i].dev_state != DEV_UNUSED &&
       !memcmp(bt_hid_device[i].bd_addr, addr, 6))
      return &bt_hid_device[i];
  return NULL;
}

// lets go of everything a device was holding and frees its slot
static void bt_release(struct bt_hid_device_S *dev) {
  // the core only learns about state changes, so a link dropped mid-press
  // would otherwise leave it stuck
  for(int i=0;i<MAX_BT_HID_REPORTS;i++) {
    if(dev->rep[i].type == REPORT_TYPE_JOYSTICK)
      hid_release_joystick(dev->state[i].joystick.js_index);
    if(dev->rep[i].type == REPORT_TYPE_KEYBOARD)
      kbd_release_all(&dev->state[i].kbd);
    if(dev->rep[i].type == REPORT_TYPE_MOUSE)
      mouse_release();
    dev->rep[i].type = REPORT_TYPE_NONE;
    memset(&dev->state[i], 0, sizeof(dev->state[i]));
  }
  dev->dev_state = DEV_UNUSED;
  dev->hid_host_cid = 0;
  dev->open = 0;
  dev->le = dev->le_type = dev->le_reading = 0;
  dev->bond = -1;
  memset(dev->trigger, 0, sizeof(dev->trigger));
  dev->handle = HCI_CON_HANDLE_INVALID;
  dev->hids_cid = 0;
  dev->name[0] = 0;
}

// asks the radio to end a device's connection, or the attempt at one
static void bt_drop(struct bt_hid_device_S *dev) {
  if(!dev->le) {
    if(dev->hid_host_cid) hid_host_disconnect(dev->hid_host_cid);
  } else if(dev->handle != HCI_CON_HANDLE_INVALID)
    gap_disconnect(dev->handle);
  else if(dev->dev_state == DEV_CONNECTING)
    gap_connect_cancel();
}

// a free slot, giving up one that was found but never connected
static struct bt_hid_device_S *bt_free_slot(void) {
  for(int i=0;i<MAX_BT_HID_DEVICES;i++)
    if(bt_hid_device[i].dev_state == DEV_UNUSED) return &bt_hid_device[i];
  for(int i=0;i<MAX_BT_HID_DEVICES;i++)
    if(bt_hid_device[i].dev_state == DEV_DETECTED) {
      bt_release(&bt_hid_device[i]);
      return &bt_hid_device[i];
    }
  return NULL;
}

// pads that pair with a code use one of these; each is tried in turn
static const char *const bt_pad_codes[] = { "0000", "1234", "1111" };
#define BT_CODES 3
static int bt_code;                     // the one to send next
static uint8_t bt_code_used;            // this attempt was asked for one
static uint8_t bt_retry;                // about to call the device again
static bd_addr_t bt_target;             // the device being connected
static char bt_target_name[BT_NAME];
static void bt_after(uint32_t ms);

static void bt_failed(uint8_t status) {
  if(bt_code_used && bt_code < BT_CODES - 1) {
    bt_code++;
    bt_code_used = 0;
    bt_retry = 1;
    bt_phase = BT_CONNECTING;
    snprintf(bt_phase_name, sizeof(bt_phase_name), "%s", bt_target_name);
    bt_stepped("THAT FAILED, NEXT CODE", -1);
    bt_after(1500);
    return;
  }
  bt_code_used = 0;
  bt_code = 0;
  bt_phase = BT_FAILED;
  bt_failure = status;
  bt_pin = 0;
}

static void bt_timeout(btstack_timer_source_t *timer) {
  UNUSED(timer);
  if(bt_retry) {
    bt_retry = 0;
    struct bt_hid_device_S *dev = get_dev_by_addr(bt_target);
    if(dev && !dev->open) bt_release(dev);
    dev = bt_free_slot();
    if(!dev) { bt_phase = BT_FAILED; return; }
    memcpy(dev->bd_addr, bt_target, 6);
    snprintf(dev->name, sizeof(dev->name), "%s", bt_target_name);
    dev->dev_state = DEV_DETECTED;
    bt_connect_found();
  } else if(bt_phase == BT_SEARCHING) {
    gap_inquiry_stop();
    bt_connect_found();
    if(bt_phase == BT_SEARCHING) bt_phase = BT_NOTHING;
    bt_le_rest();
  } else if(bt_phase == BT_CONNECTING) {
    for(int i=0;i<MAX_BT_HID_DEVICES;i++) {
      struct bt_hid_device_S *dev = &bt_hid_device[i];
      if(dev->dev_state == DEV_UNUSED || dev->open) continue;
      bt_drop(dev);
      bt_release(dev);
    }
    bt_stepped("GAVE UP AFTER 20 SECONDS", -1);
    bt_failed(0);               // ours, not the radio's
    bt_le_rest();
  }
}

static void bt_after(uint32_t ms) {
  btstack_run_loop_remove_timer(&bt_timer);
  btstack_run_loop_set_timer_handler(&bt_timer, bt_timeout);
  btstack_run_loop_set_timer(&bt_timer, ms);
  btstack_run_loop_add_timer(&bt_timer);
}

// How long a call rings (units of 0.625 ms). One radio serves Wi-Fi too, and a
// pad that is waiting answers within a second or two; the usual 15 s otherwise
#define BT_PAGE_CALLING  0x1000
#define BT_PAGE_USUAL    0x6000

// connects to a device the search found
static void bt_connect_found(void) {
  for(int i=0;i<MAX_BT_HID_DEVICES;i++) {
    struct bt_hid_device_S *dev = &bt_hid_device[i];
    if(dev->dev_state != DEV_DETECTED) continue;
    bt_phase = BT_CONNECTING;
    snprintf(bt_phase_name, sizeof(bt_phase_name), "%s", dev->name);
    dev->dev_state = DEV_CONNECTING;
    memcpy(bt_target, dev->bd_addr, 6);
    snprintf(bt_target_name, sizeof(bt_target_name), "%s", dev->name);
    bt_code_used = 0;
    if(!bt_code) bt_steps = 0;
    if(dev->le) {
      bt_le_connect(dev);
      return;
    }
    gap_set_page_timeout(BT_PAGE_USUAL);        // a call may have shortened it
    bt_stepped("CALLING THE DEVICE", -1);
    uint8_t status = hid_host_connect(dev->bd_addr, hid_host_report_mode,
                                      &dev->hid_host_cid);
    if(status != ERROR_CODE_SUCCESS) {
      // TODO: this sometimes reports a failure "ERROR_CODE_COMMAND_DISALLOWED"
      // and is actually connected, anyway.
      bt_debugf("HID host connect failed, status 0x%02x.", status);
      hid_host_disconnect(dev->hid_host_cid);
      bt_release(dev);
      bt_failed(status);
    } else
      bt_after(BT_CONNECT_MS);
    return;
  }
}

// Every change of core restarts the Pico, and a pad that was connected is then
// left flashing: it does not call back by itself. So after a start the paired
// devices are called, in turn, for about a minute.
#define BT_CALL_FIRST_MS 500
#define BT_CALL_MS       10000  // between calls
#define BT_CALL_WAITS    3      // a call still unfinished after these is dropped
#define BT_CALLS         4      // a few only: calling slows the Wi-Fi
static uint8_t bt_call_wanted;
static btstack_timer_source_t bt_caller;
static int bt_calls_made;
static uint16_t bt_calling;     // the call that is in progress
static int bt_waited;

static struct bt_hid_device_S *get_dev_by_hid_cid(uint16_t cid);
static void bt_call(btstack_timer_source_t *timer);
static void bt_start_calling(void);

static void bt_call_after(uint32_t ms) {
  btstack_run_loop_remove_timer(&bt_caller);
  btstack_run_loop_set_timer_handler(&bt_caller, bt_call);
  btstack_run_loop_set_timer(&bt_caller, ms);
  btstack_run_loop_add_timer(&bt_caller);
}

static void bt_start_calling(void) {
  bt_calls_made = 0;
  bt_calling = 0;
  gap_set_page_timeout(BT_PAGE_CALLING);
  bt_call_after(BT_CALL_FIRST_MS);
}

static void bt_call_asked(void *context) {
  UNUSED(context);
  bt_call_wanted = 1;
  if(hci_get_state() == HCI_STATE_WORKING) bt_start_calling();
  else if(hci_get_state() == HCI_STATE_OFF)
    hci_power_control(HCI_POWER_ON);    // called once it is working
}

// the end of a core session: connections stay, what was pressed is forgotten
void bluetooth_session_reset(void) {
  for(int d = 0; d < MAX_BT_HID_DEVICES; d++)
    if(bt_hid_device[d].dev_state != DEV_UNUSED)
      for(int i = 0; i < MAX_BT_HID_REPORTS; i++)
        hid_state_reset(&bt_hid_device[d].rep[i], &bt_hid_device[d].state[i]);
}

// once Wi-Fi and the server have had the radio first: switches Bluetooth on
void bluetooth_call_paired(void) {
  static btstack_context_callback_registration_t request;
  request.callback = bt_call_asked;
  btstack_run_loop_execute_on_main_thread(&request);
}

static void bt_call(btstack_timer_source_t *timer) {
  UNUSED(timer);
  if(hci_get_state() != HCI_STATE_WORKING) return;
  // A call ends when the stack says so (the slot is then open, or free). It can
  // take longer than the gap between calls, and the stack carries on whatever is
  // done here: letting go early left a pad connected with nobody listening.
  struct bt_hid_device_S *dev = bt_calling ? get_dev_by_hid_cid(bt_calling) : NULL;
  if(dev && !dev->open) {
    if(++bt_waited <= BT_CALL_WAITS) {
      bt_call_after(BT_CALL_MS);
      return;
    }
    hid_host_disconnect(bt_calling);
    bt_release(dev);
  }
  bt_calling = 0;
  bt_waited = 0;
  if(bt_calls_made >= BT_CALLS) {
    gap_set_page_timeout(BT_PAGE_USUAL);
    return;
  }

  // not while the user is adding a device
  if(bt_phase != BT_SEARCHING && bt_phase != BT_CONNECTING) {
    btstack_link_key_iterator_t it;
    bd_addr_t addr, away[MAX_BT_HID_DEVICES];
    link_key_t key;
    link_key_type_t type;
    int n = 0;
    if(gap_link_key_iterator_init(&it)) {
      while(n < MAX_BT_HID_DEVICES &&
            gap_link_key_iterator_get_next(&it, addr, key, &type))
        if(!get_dev_by_addr(addr)) memcpy(away[n++], addr, 6);
      gap_link_key_iterator_done(&it);
    }
    if(!n) {                        // all here, or none paired
      gap_set_page_timeout(BT_PAGE_USUAL);
      return;
    }
    dev = bt_free_slot();
    if(!dev) {
      gap_set_page_timeout(BT_PAGE_USUAL);
      return;
    }
    memcpy(dev->bd_addr, away[bt_calls_made % n], 6);
    dev->name[0] = 0;
    dev->dev_state = DEV_CONNECTING;
    bt_stepped("CALLING A PAIRED DEVICE", -1);
    boot_note("bluetooth: calling a paired pad");
    if(hid_host_connect(dev->bd_addr, hid_host_report_mode,
                        &dev->hid_host_cid) == ERROR_CODE_SUCCESS)
      bt_calling = dev->hid_host_cid;
    else
      bt_release(dev);
    bt_calls_made++;
  }
  bt_call_after(BT_CALL_MS);
}

// puts a device the search found into a slot, ready to be connected
static bool bt_choose(int seen) {
  if(get_dev_by_addr(bt_seen[seen].addr)) return false;
  struct bt_hid_device_S *dev = bt_free_slot();
  if(!dev) return false;
  memcpy(dev->bd_addr, bt_seen[seen].addr, 6);
  snprintf(dev->name, sizeof(dev->name), "%s", bt_seen[seen].name);
  dev->le = bt_seen[seen].le;
  dev->le_type = bt_seen[seen].le_type;
  dev->bond = -1;
  dev->handle = HCI_CON_HANDLE_INVALID;
  dev->dev_state = DEV_DETECTED;
  return true;
}

static void bt_found(bd_addr_t addr, uint32_t cod, const uint8_t *name, int length,
                     uint8_t le, uint8_t le_type) {
  int i = 0;
  while(i < bt_seen_count && memcmp(bt_seen[i].addr, addr, 6)) i++;
  if(i == MAX_BT_SEEN) return;
  if(i == bt_seen_count) {
    memcpy(bt_seen[i].addr, addr, 6);
    snprintf(bt_seen[i].name, BT_NAME, "DEVICE %02X:%02X", addr[4], addr[5]);
    bt_seen_count++;
  }
  bt_seen[i].cod = cod;
  bt_seen[i].le = le;
  bt_seen[i].le_type = le_type;
  if(name && length > 0)
    snprintf(bt_seen[i].name, BT_NAME, "%.*s", length, (const char*)name);
  // the first one found is connected without being asked
  bool chosen = false;
  for(int d = 0; d < MAX_BT_HID_DEVICES; d++)
    chosen = chosen || bt_hid_device[d].dev_state == DEV_DETECTED;
  if(bt_phase == BT_SEARCHING && !chosen && !get_dev_by_addr(addr) && bt_choose(i)) {
    bt_phase_name[0] = 0;
    bt_after(1500);             // should the stack never say that it has ended
    gap_inquiry_stop();
  }
}

// ---- what the page asks for, carried out in the stack's context ------------

#define BT_DO_SEARCH      1
#define BT_DO_CONNECT    10     // + number of the found device
#define BT_DO_FORGET     30     // + slot of the connected device
#define BT_DO_FORGET_ALL 50

static uint8_t bt_asked;

static void bt_do(void *context) {
  UNUSED(context);
  uint8_t what = bt_asked;
  if(what == BT_DO_SEARCH) {
    for(int i=0;i<MAX_BT_HID_DEVICES;i++)
      if(bt_hid_device[i].dev_state != DEV_UNUSED && !bt_hid_device[i].open) {
        bt_drop(&bt_hid_device[i]);
        bt_release(&bt_hid_device[i]);
      }
    bt_seen_count = 0;
    bt_pin = 0;
    bt_code = 0;
    bt_code_used = bt_retry = 0;
    gap_inquiry_stop();                 // refused harmlessly if none runs
    int status = gap_inquiry_start(10); // units of 1.28 s
    // "disallowed": the last one is still running, which serves as well
    if(status && status != ERROR_CODE_COMMAND_DISALLOWED) {
      bt_failed((uint8_t)status);
      return;
    }
    bt_phase = BT_SEARCHING;
    bt_after(BT_SEARCH_MS);
    memset(le_stale, 0, 6);
    bt_le_rest();                       // Low Energy devices are searched for too
  } else if(what >= BT_DO_CONNECT && what < BT_DO_CONNECT + MAX_BT_SEEN) {
    int seen = what - BT_DO_CONNECT;
    if(seen >= bt_seen_count) return;
    // not yet "connecting": stopping the search must not look like a failure
    btstack_run_loop_remove_timer(&bt_timer);
    bt_phase = BT_IDLE;
    gap_inquiry_stop();
    if(!bt_choose(seen)) return;
    bt_connect_found();
  } else if(what >= BT_DO_FORGET && what < BT_DO_FORGET + MAX_BT_HID_DEVICES) {
    struct bt_hid_device_S *dev = &bt_hid_device[what - BT_DO_FORGET];
    if(dev->dev_state == DEV_UNUSED) return;
    if(dev->le) bt_le_forget(dev);
    else gap_drop_link_key_for_bd_addr(dev->bd_addr);
    bt_drop(dev);
    bt_release(dev);
    bt_phase = BT_IDLE;
    bt_count_remembered();
    bt_le_rest();
  } else if(what == BT_DO_FORGET_ALL) {
    gap_delete_all_link_keys();
    bt_le_forget_all();
    for(int i=0;i<MAX_BT_HID_DEVICES;i++) {
      if(bt_hid_device[i].dev_state == DEV_UNUSED) continue;
      bt_drop(&bt_hid_device[i]);
      bt_release(&bt_hid_device[i]);
    }
    bt_phase = BT_IDLE;
    bt_count_remembered();
    bt_le_rest();
  }
}

void bluetooth_page(ls_line_t line, void *context, uint8_t action) {
  static btstack_context_callback_registration_t request;
  static char text[64];
  static unsigned turn;

  if(action) {
    bt_asked = action;
    request.callback = bt_do;
    // hands the work to the stack, which also wakes it
    btstack_run_loop_execute_on_main_thread(&request);
    // so that the page below shows what is about to happen
    if(action == BT_DO_SEARCH) { bt_phase = BT_SEARCHING; bt_seen_count = 0; }
  }

#define TEXT(s) line(context, LP_LINE_TEXT, 0, (s))
  line(context, LP_LINE_LIVE, 0, "");
  if(hci_get_state() != HCI_STATE_WORKING) {
    TEXT("BLUETOOTH IS STARTING ...");
    return;
  }

  int connected = 0;
  for(int i=0;i<MAX_BT_HID_DEVICES;i++) {
    if(!bt_hid_device[i].open) continue;
    if(!connected++) TEXT("CONNECTED");
    snprintf(text, sizeof(text), "  %s", bt_hid_device[i].name);
    TEXT(text);
    line(context, LP_LINE_HOLD, (uint8_t)(BT_DO_FORGET + i), "  HOLD FIRE TO FORGET IT");
  }
  if(connected) TEXT(" ");

  if(bt_pin) {
    TEXT("ON THE KEYBOARD TYPE 123456, THEN ENTER");
  } else switch(bt_phase) {
  case BT_SEARCHING:
    snprintf(text, sizeof(text), "SEARCHING %.*s", (int)(++turn % 4), "...");
    TEXT(text);
    TEXT("PUT THE DEVICE INTO PAIRING MODE NOW");
    break;
  case BT_CONNECTING:
    snprintf(text, sizeof(text), "CONNECTING TO %s %.*s", bt_phase_name,
             (int)(++turn % 4), "...");
    TEXT(text);
    break;
  case BT_NOTHING:
    TEXT("NOTHING NEW FOUND.");
    TEXT("IS IT FLASHING? THEN ADD IT AGAIN.");
    break;
  case BT_FAILED:
    if(bt_failure)
      snprintf(text, sizeof(text), "COULD NOT CONNECT (CODE %02X).", bt_failure);
    else
      snprintf(text, sizeof(text), "COULD NOT CONNECT: NO ANSWER.");
    TEXT(text);
    TEXT("PUT IT INTO PAIRING MODE AND TRY AGAIN.");
    break;
  default:
    if(!connected) {
      TEXT(bt_remembered ? "SWITCH A PAIRED DEVICE ON AND IT" : "NO DEVICE IS PAIRED.");
      if(bt_remembered) TEXT("CONNECTS BY ITSELF.");
    }
    break;
  }

  // anything found that is not connected can be chosen by hand
  if(bt_phase != BT_CONNECTING)
    for(int i=0;i<bt_seen_count;i++) {
      struct bt_hid_device_S *dev = get_dev_by_addr(bt_seen[i].addr);
      if(dev && dev->open) continue;
      snprintf(text, sizeof(text), "CONNECT %s", bt_seen[i].name);
      line(context, LP_LINE_ACTION, (uint8_t)(BT_DO_CONNECT + i), text);
    }

  TEXT(" ");
  line(context, LP_LINE_ACTION, BT_DO_SEARCH, "ADD A DEVICE");
  TEXT(" ");
  TEXT("XBOX: HOLD THE PAIR BUTTON ON TOP");
  TEXT("UNTIL THE LOGO FLASHES FAST.");
  TEXT("STADIA: HOLD STADIA AND Y UNTIL THE");
  TEXT("LIGHT PULSES ORANGE.");
  TEXT("8BITDO: SWITCH ON WITH B AND START,");
  TEXT("THEN HOLD ITS PAIR BUTTON.");
  if(bt_steps && !connected) {
    TEXT(" ");
    TEXT("WHAT HAPPENED LAST:");
    for(int i=0;i<bt_steps;i++) {
      snprintf(text, sizeof(text), "  %s", bt_step[i]);
      TEXT(text);
    }
  }
  if(bt_remembered) {
    TEXT(" ");
    snprintf(text, sizeof(text), "PAIRED DEVICES KEPT: %d", bt_remembered);
    TEXT(text);
    line(context, LP_LINE_HOLD, BT_DO_FORGET_ALL, "HOLD FIRE TO FORGET THEM ALL");
  }
#undef TEXT
}

static struct bt_hid_device_S *get_dev_by_hid_cid(uint16_t cid) {
  for(int i=0;i<MAX_BT_HID_DEVICES;i++)
    if(bt_hid_device[i].dev_state != DEV_UNUSED && !bt_hid_device[i].le)
      if(bt_hid_device[i].hid_host_cid == cid)
	return &bt_hid_device[i];
  
  return NULL;
}

// takes a device's description of its reports, from either kind of connection
static void bt_describe(struct bt_hid_device_S *dev, const uint8_t *hid_descriptor,
                        uint16_t hid_descriptor_len) {
  // Bluetooth devices have a tendency to report mutliple report types. This happens less often with
  // USB devices as these can have multiple interfaces and can expose different capabilities that way.

  // clear all reports. Also zero .state[i]: it's a union whose
  // previous interpretation (e.g. a joystick/mouse from an
  // earlier connection reusing this same dev entry) isn't
  // cleared anywhere else, so without this a keyboard that
  // disconnects before its first real report could have
  // kbd_release_all() read stale bytes left over from a
  // different device type as if they were already-held PS2 keys
  for(int i=0;i<MAX_BT_HID_REPORTS;i++) {
    // the HID descriptor can be re-announced on the same
    // connection without a prior HID_SUBEVENT_CONNECTION_CLOSED -
    // release any joystick slot this report already held before
    // the memset below wipes js_index, or that bitmap slot leaks
    // permanently (never freed, since the disconnect path that
    // normally calls hid_release_joystick() never ran for it)
    if(dev->rep[i].type == REPORT_TYPE_JOYSTICK)
      hid_release_joystick(dev->state[i].joystick.js_index);
    // same reasoning for a stale keyboard: release any keys this
    // report already sent as a real PS2 make before the memset
    // below wipes ps2_keys/ps2_modifiers, or the core believes
    // those keys stay held forever - exactly the stuck-key bug
    // kbd_release_all() exists to avoid
    if(dev->rep[i].type == REPORT_TYPE_KEYBOARD)
      kbd_release_all(&dev->state[i].kbd);
    dev->rep[i].type = REPORT_TYPE_NONE;
    memset(&dev->state[i], 0, sizeof(dev->state[i]));
  }

  // parse all report descriptors
  const uint8_t *whole = hid_descriptor;
  uint16_t whole_len = hid_descriptor_len;
  for(int i=0;(i<MAX_BT_HID_REPORTS) && hid_descriptor_len;i++)  {
    uint16_t rbytes;
    if(parse_report_descriptor(hid_descriptor, hid_descriptor_len, &dev->rep[i], &rbytes)) {
      if(dev->rep[i].type == REPORT_TYPE_JOYSTICK) {
        dev->state[i].joystick.js_index = hid_allocate_joystick();
        // no free joystick slot (all 8 taken) - drop this report
        // rather than send an out-of-range index to the core over SPI
        if(dev->state[i].joystick.js_index == HID_JOYSTICK_NONE)
          dev->rep[i].type = REPORT_TYPE_NONE;
      }

      // report descriptors successfully parsed, try to parse further descriptors
      hid_descriptor_len -= rbytes;
      hid_descriptor += rbytes;

    } else
      hid_descriptor_len = 0;
  }

  memset(dev->trigger, 0, sizeof(dev->trigger));
  for(int i=0;i<MAX_BT_HID_REPORTS && dev->le;i++)
    if(dev->rep[i].type == REPORT_TYPE_JOYSTICK)
      bt_order_buttons(whole, whole_len, &dev->rep[i], i ? NULL : dev->trigger);

  // check if any usable report has been found
  if(dev->rep[0].type == REPORT_TYPE_NONE) {        
    // report parsing failed, reject device
    bt_stepped("DESCRIPTION NOT UNDERSTOOD", -1);
    bt_drop(dev);
  }
}

// one input report: its number first, if the device numbers them
static void bt_input(struct bt_hid_device_S *dev, const uint8_t *data, uint16_t len) {
  for(int i=0;i<MAX_BT_HID_REPORTS;i++)
    if(!dev->le) bt_arrange_buttons(dev->name, &dev->rep[i]);

  // the first report's analogue triggers, added to it as two more buttons
  uint8_t with[65];
  bool numbered = dev->rep[0].report_id_present;
  if((dev->trigger[0].size || dev->trigger[1].size) && len < sizeof(with) &&
     len == dev->rep[0].report_size + numbered &&
     (!numbered || data[0] == dev->rep[0].report_id)) {
    memcpy(with, data, len);
    with[len] = bt_press_triggers(dev->trigger, data + numbered);
    data = with;
  }

  // If no report id is included in a the report, then only
  // one type of report can exist as otherwise the different
  // reports could not be distinguished.
  if(!dev->rep[0].report_id_present) {
    hid_parse(&dev->rep[0], &dev->state[0], data, len);
  } else {
    // report id's are present, so check which report description
    // the current report matches
    for(int i=0;i<MAX_BT_HID_REPORTS;i++) {
      // check report id if present
      if(dev->rep[i].report_id_present && (len-1 == dev->rep[i].report_size)) {
        if(data[0] == dev->rep[i].report_id) {
          bt_debugf("report %d matches id %d", i, dev->rep[i].report_id);
          hid_parse(&dev->rep[i], &dev->state[i], data, len);
        }
      }
    }
  }
}

static void packet_handler (uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size){
  UNUSED(channel);
  UNUSED(size);

  //bt_debugf("packet_handler(%d, %d, %d)", packet_type, channel, size);
  //  if(size) hexdump(packet, size);
  
  bd_addr_t event_addr;
  uint32_t  class_of_device;
  uint8_t   status;
  
  switch (packet_type) {
  case HCI_EVENT_PACKET:
    bt_follow(packet);
    switch (hci_event_packet_get_type(packet)) {
    case BTSTACK_EVENT_STATE:
      if (btstack_event_state_get_state(packet) == HCI_STATE_WORKING) {
	bt_debugf("BTStack up and working");
	bt_count_remembered();
	if(bt_call_wanted) bt_start_calling();
	bt_le_rest();                   // listens for paired Low Energy pads
	// Stuff to be done if the stack is fully initialized may go here
	// (e.g. scan for devices)
      }
      break;

    case GAP_EVENT_INQUIRY_RESULT:
      // get class of device, mask Limited Discoverable Mode
      class_of_device = gap_event_inquiry_result_get_class_of_device(packet) & 0xdfff;
      gap_event_inquiry_result_get_bd_addr(packet, event_addr);

      // peripherals: joystick, gamepad, keyboard, pointing device
      if((class_of_device == 0x504) || (class_of_device == 0x508) ||
         (class_of_device == 0x540) || (class_of_device == 0x580))
        bt_found(event_addr, class_of_device,
                 gap_event_inquiry_result_get_name_available(packet) ?
                   gap_event_inquiry_result_get_name(packet) : NULL,
                 gap_event_inquiry_result_get_name_available(packet) ?
                   gap_event_inquiry_result_get_name_len(packet) : 0, 0, 0);
      break;

    case GAP_EVENT_ADVERTISING_REPORT:
    case HCI_EVENT_META_GAP:
    case HCI_EVENT_DISCONNECTION_COMPLETE:
      bt_le_hci(packet);
      break;
      
    case GAP_EVENT_INQUIRY_COMPLETE:
      bt_debugf("GAP_EVENT_INQUIRY_COMPLETE");
      bt_connect_found();       // the timer ends a search that found nothing
      break;

    // a reconnecting device's name, asked for once it is connected
    case HCI_EVENT_REMOTE_NAME_REQUEST_COMPLETE: {
      if(hci_event_remote_name_request_complete_get_status(packet)) break;
      hci_event_remote_name_request_complete_get_bd_addr(packet, event_addr);
      struct bt_hid_device_S *dev = get_dev_by_addr(event_addr);
      if(dev)
        snprintf(dev->name, sizeof(dev->name), "%s",
                 hci_event_remote_name_request_complete_get_remote_name(packet));
    } break;
      
    // "just works" pairing waits for a yes or no, and the stack does not
    // give one by itself: yes only while a device is being added
    case HCI_EVENT_USER_CONFIRMATION_REQUEST:
      hci_event_user_confirmation_request_get_bd_addr(packet, event_addr);
      if(bt_phase == BT_SEARCHING || bt_phase == BT_CONNECTING) {
        gap_ssp_confirmation_response(event_addr);
        bt_stepped("CONFIRMED", -1);
      } else {
        gap_ssp_confirmation_negative(event_addr);
        bt_stepped("REFUSED: NOT ADDING A DEVICE", -1);
      }
      break;

    case HCI_EVENT_PIN_CODE_REQUEST:
      // inform about pin code request
      hci_event_pin_code_request_get_bd_addr(packet, event_addr);
      if(bt_is_keyboard(event_addr)) {
        gap_pin_code_response(event_addr, "123456");
        bt_pin = 1;
        bt_stepped("CODE ASKED: 123456", -1);
      } else {
        gap_pin_code_response(event_addr, bt_pad_codes[bt_code]);
        bt_code_used = 1;
        char step[34];
        snprintf(step, sizeof(step), "CODE ASKED: SENT %s", bt_pad_codes[bt_code]);
        bt_stepped(step, -1);
      }
      break;

    case HCI_EVENT_HID_META:
      // bt_debugf("HCI_EVENT_HID_META(0x%02x)", hci_event_hid_meta_get_subevent_code(packet));
      
      switch (hci_event_hid_meta_get_subevent_code(packet)) {
      case HID_SUBEVENT_SNIFF_SUBRATING_PARAMS:
	bt_debugf("HID_SUBEVENT_SNIFF_SUBRATING_PARAMS");
	break;
	
      case HID_SUBEVENT_INCOMING_CONNECTION: {
	// There is an incoming connection: we can accept it or decline it.
	// The hid_host_report_mode in the hid_host_accept_connection function 
	// allows the application to request a protocol mode. 
	// For available protocol modes, see hid_protocol_mode_t in btstack_hid.h file. 
	uint16_t hid_cid = hid_subevent_incoming_connection_get_hid_cid(packet);
	bd_addr_t from;
	hid_subevent_incoming_connection_get_address(packet, from);

	if(!bt_paired_before(from) && bt_phase != BT_SEARCHING &&
	   bt_phase != BT_CONNECTING) {
	  hid_host_decline_connection(hid_cid);
	  return;
	}
	// switched off and on again before the old link was missed
	struct bt_hid_device_S *dev = get_dev_by_addr(from);
	if(dev) bt_release(dev);
	else dev = bt_free_slot();
	if(!dev) {
	  hid_host_decline_connection(hid_cid);
	  return;
	}
	memcpy(dev->bd_addr, from, 6);
	snprintf(dev->name, sizeof(dev->name), "%s", bt_name_of(from));
	dev->dev_state = DEV_CONNECTING;
	dev->hid_host_cid = hid_cid;

	// Stop any inquiry in progress
	gap_inquiry_stop();
	
	bt_debugf("Accepting incoming connection from %s", bd_addr_to_str(dev->bd_addr));
	hid_host_accept_connection(hid_cid, hid_host_report_mode);
      } break;
	
      case HID_SUBEVENT_CONNECTION_OPENED: {
	struct bt_hid_device_S *dev = get_dev_by_hid_cid(hid_subevent_connection_opened_get_hid_cid(packet));

	// a paired pad whose connection opens with no slot kept for it is taken in
	// all the same: otherwise it is connected and everything it says is ignored
	if(!dev && !hid_subevent_connection_opened_get_status(packet)) {
	  bd_addr_t from;
	  hid_subevent_connection_opened_get_bd_addr(packet, from);
	  if(bt_paired_before(from) && !get_dev_by_addr(from) && (dev = bt_free_slot())) {
	    memcpy(dev->bd_addr, from, 6);
	    dev->name[0] = 0;
	    dev->dev_state = DEV_CONNECTING;
	    dev->hid_host_cid = hid_subevent_connection_opened_get_hid_cid(packet);
	    bt_stepped("TAKEN IN AFTER ALL", -1);
	  }
	}

	if(!dev)
	  bt_debugf("HID_SUBEVENT_CONNECTION_OPENED: No matching device entry");
	else {	
	  // The status field of this event indicates if the control and interrupt
	  // connections were opened successfully.
	  status = hid_subevent_connection_opened_get_status(packet);
	  bt_stepped("CONTROLS OPENED", status);
	  if (status != ERROR_CODE_SUCCESS) {
	    bt_debugf("Connection failed, status 0x%02x", status);
	    // a device that did not answer must not keep its slot
	    bt_release(dev);
	    if(bt_phase == BT_CONNECTING) bt_failed(status);
	    return;
	  }

	  dev->hid_host_cid = hid_subevent_connection_opened_get_hid_cid(packet);
	  dev->open = 1;
	  bt_debugf("HID Host connected.");
	  if(!dev->name[0]) {
	    snprintf(dev->name, sizeof(dev->name), "DEVICE %02X:%02X",
	             dev->bd_addr[4], dev->bd_addr[5]);
	    gap_remote_name_request(dev->bd_addr, 1, 0);
	  } else if(!strncmp(dev->name, "DEVICE ", 7))
	    gap_remote_name_request(dev->bd_addr, 1, 0);
	  btstack_run_loop_remove_timer(&bt_timer);
	  bt_code = 0;
	  bt_code_used = bt_retry = 0;
	  bt_phase = BT_CONNECTED;
	  bt_pin = 0;
	  bt_count_remembered();
	}
      } break;

      case HID_SUBEVENT_DESCRIPTOR_AVAILABLE: {
	struct bt_hid_device_S *dev = get_dev_by_hid_cid(hid_subevent_descriptor_available_get_hid_cid(packet));

	if(!dev)
	  bt_debugf("HID_SUBEVENT_DESCRIPTOR_AVAILABLE: No matching device entry");
	else {	
	  bt_debugf("HID_SUBEVENT_DESCRIPTOR_AVAILABLE");
	  // This event follows a HID_SUBEVENT_CONNECTION_OPENED event. 
	  // For incoming connections, i.e. HID Device initiating the connection,
	  // the HID_SUBEVENT_DESCRIPTOR_AVAILABLE is delayed, and some HID  
	  // reports may be received via HID_SUBEVENT_REPORT event. It is up to 
	  // the application if these reports should be buffered or ignored until 
	  // the HID descriptor is available.
	  status = hid_subevent_descriptor_available_get_status(packet);
	  bt_stepped("DESCRIPTION READ", status);
	  if(status == ERROR_CODE_SUCCESS) {
	    const uint8_t *hid_descriptor = hid_descriptor_storage_get_descriptor_data(dev->hid_host_cid);
	    uint16_t hid_descriptor_len = hid_descriptor_storage_get_descriptor_len(dev->hid_host_cid);
	    bt_debugf("hid descriptor (%d):", hid_descriptor_len);
	    hexdump(hid_descriptor, hid_descriptor_len);

	    bt_describe(dev, hid_descriptor, hid_descriptor_len);

	  } else {
	    fatal_debugf("Cannot handle input report, HID Descriptor is not available, status 0x%02x", status);
	    hid_host_disconnect(dev->hid_host_cid);
	  }
	}
      } break;
	
      case HID_SUBEVENT_REPORT: {
	struct bt_hid_device_S *dev = get_dev_by_hid_cid(hid_subevent_report_get_hid_cid(packet));

	if(!dev)
	  bt_debugf("HID_SUBEVENT_REPORT: No matching device entry");
	else {
	  bt_debugf("HID_SUBEVENT_REPORT");

	  uint8_t const* data = hid_subevent_report_get_report(packet);
	  uint16_t len = hid_subevent_report_get_report_len(packet);

	  printf("Report "); hexdump(data, len);
	  
	  if(data[0] == 0xa1)	   // report type: "input report"
	    bt_input(dev, data + 1, len - 1);
	}
      } break;
	
      case HID_SUBEVENT_SET_PROTOCOL_RESPONSE:
	// For incoming connections, the library will set the protocol mode of the
	// HID Device as requested in the call to hid_host_accept_connection. The event 
	// reports the result. For connections initiated by calling hid_host_connect, 
	// this event will occur only if the established report mode is boot mode.
	status = hid_subevent_set_protocol_response_get_handshake_status(packet);
	if (status != HID_HANDSHAKE_PARAM_TYPE_SUCCESSFUL){
	  bt_debugf("Error set protocol, status 0x%02x", status);
	  break;
	}
	switch ((hid_protocol_mode_t)hid_subevent_set_protocol_response_get_protocol_mode(packet)){
	case HID_PROTOCOL_MODE_BOOT:
	  bt_debugf("Protocol mode set: BOOT.");
	  break;  
	case HID_PROTOCOL_MODE_REPORT:
	  bt_debugf("Protocol mode set: REPORT.");
	  break;
	default:
	  bt_debugf("Unknown protocol mode.");
	  break; 
	}
	break;
	
      case HID_SUBEVENT_CONNECTION_CLOSED: {
	struct bt_hid_device_S *dev = get_dev_by_hid_cid(hid_subevent_connection_closed_get_hid_cid(packet));

	if(!dev)
	  bt_debugf("HID_SUBEVENT_CONNECTION_CLOSED: No matching device entry");
	else {	
	  bt_debugf("HID Host disconnected.");
	  // The connection was closed.

	  bt_release(dev);
	  if(bt_phase == BT_CONNECTED) bt_phase = BT_IDLE;
	  bt_count_remembered();
	}
      } break;
        
      default:
	break;				    
      }
      break;

    default:
      // bt_debugf("HCI_EVENT(0x%02x)", hci_event_packet_get_type(packet));
      break;
    }
    break;
  }
}

// ---- Low Energy: HID over GATT (Xbox, Stadia) --------------------------------
//
// Such a pad never calls: it announces itself, and the host connects. So while a
// paired one is away, the radio listens for it, a tenth of the time (Wi-Fi
// shares it); during a search, half the time.

#define LE_SEARCH_INTERVAL 96   // units of 0.625 ms
#define LE_WAIT_INTERVAL  480
#define LE_WINDOW          48
#define LE_DIAL_MS       5000   // a paired pad that was heard but does not answer
#define LE_SETUP_MS     15000   // connected, but never ready

enum { LE_OFF, LE_WAITING, LE_SEARCH };
static uint8_t le_listening;
static btstack_timer_source_t le_timer;

static struct bt_hid_device_S *get_dev_by_handle(hci_con_handle_t handle) {
  for(int i=0;i<MAX_BT_HID_DEVICES;i++)
    if(bt_hid_device[i].dev_state != DEV_UNUSED && bt_hid_device[i].le &&
       bt_hid_device[i].handle == handle) return &bt_hid_device[i];
  return NULL;
}

static struct bt_hid_device_S *get_dev_by_hids_cid(uint16_t cid) {
  for(int i=0;i<MAX_BT_HID_DEVICES;i++)
    if(bt_hid_device[i].dev_state != DEV_UNUSED && bt_hid_device[i].le &&
       bt_hid_device[i].le_reading && bt_hid_device[i].hids_cid == cid)
      return &bt_hid_device[i];
  return NULL;
}

// the one being connected to: asked for, no link yet
static struct bt_hid_device_S *le_dialled(void) {
  for(int i=0;i<MAX_BT_HID_DEVICES;i++)
    if(bt_hid_device[i].dev_state == DEV_CONNECTING && bt_hid_device[i].le &&
       bt_hid_device[i].handle == HCI_CON_HANDLE_INVALID) return &bt_hid_device[i];
  return NULL;
}

// the paired devices, from the stack's own store
static bool le_bond(int i, int *type, bd_addr_t addr) {
  sm_key_t irk;
  *type = BD_ADDR_TYPE_UNKNOWN;
  le_device_db_info(i, type, addr, irk);
  return *type != BD_ADDR_TYPE_UNKNOWN;
}

static int bt_le_bonds(void) {
  int n = 0, type;
  bd_addr_t addr;
  for(int i = 0; i < le_device_db_max_count(); i++) n += le_bond(i, &type, addr);
  return n;
}

static bool le_paired(uint8_t type, const uint8_t *addr) {
  int t;
  bd_addr_t a;
  for(int i = 0; i < le_device_db_max_count(); i++)
    if(le_bond(i, &t, a) && t == type && !memcmp(a, addr, 6)) return true;
  return false;
}

// a pad's address may change: its pairing is known by number once connected
static void bt_le_forget(struct bt_hid_device_S *dev) {
  int type;
  bd_addr_t addr;
  if(dev->bond >= 0 && le_bond(dev->bond, &type, addr))
    gap_delete_bonding((bd_addr_type_t)type, addr);
  else
    gap_delete_bonding((bd_addr_type_t)dev->le_type, dev->bd_addr);
}

static void bt_le_forget_all(void) {
  int type;
  bd_addr_t addr;
  for(int i = 0; i < le_device_db_max_count(); i++)
    if(le_bond(i, &type, addr)) gap_delete_bonding((bd_addr_type_t)type, addr);
}

static bool le_one_away(void) {
  int type;
  bd_addr_t addr;
  for(int i = 0; i < le_device_db_max_count(); i++) {
    if(!le_bond(i, &type, addr) || !memcmp(addr, le_stale, 6)) continue;
    bool here = get_dev_by_addr(addr) != NULL;
    for(int d = 0; d < MAX_BT_HID_DEVICES; d++)
      here = here || (bt_hid_device[d].dev_state != DEV_UNUSED &&
                      bt_hid_device[d].le && bt_hid_device[d].bond == i);
    if(!here) return true;
  }
  return false;
}

// listens, or not, as things now stand
static void bt_le_rest(void) {
  if(hci_get_state() != HCI_STATE_WORKING) return;
  uint8_t want = LE_OFF;
  if(!le_dialled()) {
    if(bt_phase == BT_SEARCHING) want = LE_SEARCH;
    else if(bt_phase != BT_CONNECTING && le_one_away()) want = LE_WAITING;
  }
  if(want == le_listening) return;
  if(le_listening != LE_OFF) gap_stop_scan();
  le_listening = want;
  if(want == LE_OFF) return;
  // active while searching: the name is often only in the second answer
  gap_set_scan_parameters(want == LE_SEARCH, want == LE_SEARCH ?
                          LE_SEARCH_INTERVAL : LE_WAIT_INTERVAL, LE_WINDOW);
  gap_start_scan();
}

static void le_timed_out(btstack_timer_source_t *timer) {
  UNUSED(timer);
  for(int i=0;i<MAX_BT_HID_DEVICES;i++) {
    struct bt_hid_device_S *dev = &bt_hid_device[i];
    if(dev->dev_state != DEV_CONNECTING || !dev->le || dev->open) continue;
    bool asked = bt_phase == BT_CONNECTING && !memcmp(dev->bd_addr, bt_target, 6);
    bt_drop(dev);
    bt_release(dev);
    if(asked) {
      btstack_run_loop_remove_timer(&bt_timer);
      bt_stepped("NO ANSWER FROM THE PAD", -1);
      bt_failed(0);
    }
  }
  bt_le_rest();
}

static void le_within(uint32_t ms) {
  btstack_run_loop_remove_timer(&le_timer);
  btstack_run_loop_set_timer_handler(&le_timer, le_timed_out);
  btstack_run_loop_set_timer(&le_timer, ms);
  btstack_run_loop_add_timer(&le_timer);
}

static void le_dial(struct bt_hid_device_S *dev) {
  dev->dev_state = DEV_CONNECTING;
  bt_le_rest();                 // no listening while connecting
  uint8_t status = gap_connect(dev->bd_addr, (bd_addr_type_t)dev->le_type);
  if(status != ERROR_CODE_SUCCESS) {
    bt_stepped("COULD NOT CALL", status);
    bt_release(dev);
    if(bt_phase == BT_CONNECTING) bt_failed(status);
    bt_le_rest();
  }
}

// connects to a device the search found
static void bt_le_connect(struct bt_hid_device_S *dev) {
  struct bt_hid_device_S *other = le_dialled();
  if(other && other != dev) {   // one attempt at a time
    bt_drop(other);
    bt_release(other);
  }
  btstack_run_loop_remove_timer(&le_timer);
  bt_after(BT_CONNECT_MS);
  le_dial(dev);
}

// a paired pad has been heard while waiting for it
static void le_come_back(uint8_t type, bd_addr_t addr) {
  if(le_listening != LE_WAITING || le_dialled() || get_dev_by_addr(addr) ||
     !memcmp(addr, le_stale, 6)) return;
  struct bt_hid_device_S *dev = bt_free_slot();
  if(!dev) return;
  memcpy(dev->bd_addr, addr, 6);
  dev->name[0] = 0;
  dev->le = 1;
  dev->le_type = type;
  dev->bond = -1;
  dev->handle = HCI_CON_HANDLE_INVALID;
  bt_stepped("A PAIRED PAD IS THERE", -1);
  le_within(LE_DIAL_MS);
  le_dial(dev);
}

// does this announcement come from something to play or type with?
static bool le_is_input(const uint8_t *data, uint8_t length, const uint8_t **name,
                        int *name_length) {
  bool input = false;
  ad_context_t at;
  *name = NULL;
  *name_length = 0;
  for(ad_iterator_init(&at, length, data); ad_iterator_has_more(&at);
      ad_iterator_next(&at)) {
    uint8_t kind = ad_iterator_get_data_type(&at);
    uint8_t n = ad_iterator_get_data_len(&at);
    const uint8_t *d = ad_iterator_get_data(&at);
    if(kind == BLUETOOTH_DATA_TYPE_COMPLETE_LIST_OF_16_BIT_SERVICE_CLASS_UUIDS ||
       kind == BLUETOOTH_DATA_TYPE_INCOMPLETE_LIST_OF_16_BIT_SERVICE_CLASS_UUIDS) {
      for(int i = 0; i + 1 < n; i += 2)
        if((d[i] | d[i + 1] << 8) == ORG_BLUETOOTH_SERVICE_HUMAN_INTERFACE_DEVICE)
          input = true;
    } else if(kind == BLUETOOTH_DATA_TYPE_APPEARANCE && n >= 2) {
      unsigned what = d[0] | d[1] << 8;
      if(what >= 0x03c0 && what <= 0x03c4) input = true;   // HID, to gamepad
    } else if((kind == BLUETOOTH_DATA_TYPE_COMPLETE_LOCAL_NAME ||
               kind == BLUETOOTH_DATA_TYPE_SHORTENED_LOCAL_NAME) && n) {
      *name = d;
      *name_length = n;
    }
  }
  return input;
}

static void le_heard(const uint8_t *packet) {
  bd_addr_t addr;
  gap_event_advertising_report_get_address(packet, addr);
  uint8_t type = gap_event_advertising_report_get_address_type(packet);
  if(le_listening == LE_WAITING) {
    if(le_paired(type, addr)) le_come_back(type, addr);
    // a changing private address: asked whose it is
    else if(type == BD_ADDR_TYPE_LE_RANDOM && (addr[0] & 0xc0) == 0x40)
      sm_address_resolution_lookup(type, addr);
    return;
  }
  if(le_listening != LE_SEARCH || bt_phase != BT_SEARCHING) return;
  const uint8_t *name;
  int length;
  bool input = le_is_input(gap_event_advertising_report_get_data(packet),
                           gap_event_advertising_report_get_data_length(packet),
                           &name, &length);
  if(input || le_paired(type, addr))
    bt_found(addr, 0x508, name, length, 1, type);
  else if(name)                 // a name for one already found
    for(int i = 0; i < bt_seen_count; i++)
      if(bt_seen[i].le && !memcmp(bt_seen[i].addr, addr, 6)) {
        snprintf(bt_seen[i].name, BT_NAME, "%.*s", length, (const char*)name);
        struct bt_hid_device_S *dev = get_dev_by_addr(addr);
        if(dev) snprintf(dev->name, sizeof(dev->name), "%s", bt_seen[i].name);
      }
}

static void le_gatt(uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size);

// encrypted: its reports can be asked for
static void le_secured(struct bt_hid_device_S *dev) {
  dev->bond = sm_le_device_index(dev->handle);
  if(dev->le_reading || dev->open) return;
  uint8_t status = hids_host_connect(dev->handle, le_gatt, HID_PROTOCOL_MODE_REPORT,
                                     &dev->hids_cid);
  if(status != ERROR_CODE_SUCCESS) {
    bt_stepped("CONTROLS REFUSED", status);
    bt_drop(dev);
    bt_release(dev);
    if(bt_phase == BT_CONNECTING) bt_failed(status);
    return;
  }
  dev->le_reading = 1;
}

// the name of a pad that came back, which it did not announce
static void le_name(uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size) {
  UNUSED(packet_type);
  UNUSED(channel);
  UNUSED(size);
  if(hci_event_packet_get_type(packet) != GATT_EVENT_CHARACTERISTIC_VALUE_QUERY_RESULT)
    return;
  struct bt_hid_device_S *dev = get_dev_by_handle(
    gatt_event_characteristic_value_query_result_get_handle(packet));
  if(dev)
    snprintf(dev->name, sizeof(dev->name), "%.*s",
             (int)gatt_event_characteristic_value_query_result_get_value_length(packet),
             (const char*)gatt_event_characteristic_value_query_result_get_value(packet));
}

static void le_gatt(uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size) {
  UNUSED(packet_type);
  UNUSED(channel);
  UNUSED(size);
  if(hci_event_packet_get_type(packet) != HCI_EVENT_GATTSERVICE_META) return;
  switch(hci_event_gattservice_meta_get_subevent_code(packet)) {
  case GATTSERVICE_SUBEVENT_HID_SERVICE_CONNECTED: {
    struct bt_hid_device_S *dev = get_dev_by_hids_cid(
      gattservice_subevent_hid_service_connected_get_hids_cid(packet));
    if(!dev) return;
    uint8_t status = gattservice_subevent_hid_service_connected_get_status(packet);
    bt_stepped("CONTROLS OPENED", status);
    btstack_run_loop_remove_timer(&le_timer);
    if(status != ERROR_CODE_SUCCESS) {
      bt_drop(dev);
      bt_release(dev);
      if(bt_phase == BT_CONNECTING) bt_failed(status);
      bt_le_rest();
      return;
    }
    dev->open = 1;
    if(!dev->name[0] || !strncmp(dev->name, "DEVICE ", 7)) {
      if(!dev->name[0])
        snprintf(dev->name, sizeof(dev->name), "DEVICE %02X:%02X",
                 dev->bd_addr[4], dev->bd_addr[5]);
      gatt_client_read_value_of_characteristics_by_uuid16(le_name, dev->handle,
        0x0001, 0xffff, ORG_BLUETOOTH_CHARACTERISTIC_GAP_DEVICE_NAME);
    }
    if(bt_phase == BT_CONNECTING) {
      btstack_run_loop_remove_timer(&bt_timer);
      bt_phase = BT_CONNECTED;
    }
    bt_count_remembered();
    bt_describe(dev, hids_host_descriptor_storage_get_descriptor_data(dev->hids_cid, 0),
                hids_host_descriptor_storage_get_descriptor_len(dev->hids_cid, 0));
    bt_le_rest();
  } break;

  case GATTSERVICE_SUBEVENT_HID_REPORT: {
    struct bt_hid_device_S *dev = get_dev_by_hids_cid(
      gattservice_subevent_hid_report_get_hids_cid(packet));
    if(!dev || !dev->open) return;
    const uint8_t *data = gattservice_subevent_hid_report_get_report(packet);
    uint16_t len = gattservice_subevent_hid_report_get_report_len(packet);
    // a number is always put first, a nought if the device has none
    if(len && !dev->rep[0].report_id_present) { data++; len--; }
    if(len) bt_input(dev, data, len);
  } break;

  default:
    break;
  }
}

static void le_security(uint8_t packet_type, uint16_t channel, uint8_t *packet, uint16_t size) {
  UNUSED(channel);
  UNUSED(size);
  if(packet_type != HCI_EVENT_PACKET) return;
  // a new pairing is agreed to only while a device is being added
  bool adding = bt_phase == BT_SEARCHING || bt_phase == BT_CONNECTING;
  switch(hci_event_packet_get_type(packet)) {
  case SM_EVENT_JUST_WORKS_REQUEST: {
    hci_con_handle_t h = sm_event_just_works_request_get_handle(packet);
    if(adding) { sm_just_works_confirm(h); bt_stepped("CONFIRMED", -1); }
    else { sm_bonding_decline(h); bt_stepped("REFUSED: NOT ADDING A DEVICE", -1); }
  } break;
  case SM_EVENT_NUMERIC_COMPARISON_REQUEST: {
    hci_con_handle_t h = sm_event_numeric_comparison_request_get_handle(packet);
    if(adding) sm_numeric_comparison_confirm(h);
    else sm_bonding_decline(h);
  } break;
  case SM_EVENT_PAIRING_COMPLETE: {
    struct bt_hid_device_S *dev =
      get_dev_by_handle(sm_event_pairing_complete_get_handle(packet));
    if(!dev) return;
    uint8_t status = sm_event_pairing_complete_get_status(packet);
    bt_stepped("PAIRING", status);
    if(status == ERROR_CODE_SUCCESS) le_secured(dev);
    else {
      bt_drop(dev);
      bt_release(dev);
      if(bt_phase == BT_CONNECTING) bt_failed(status);
    }
  } break;
  case SM_EVENT_REENCRYPTION_COMPLETE: {
    hci_con_handle_t h = sm_event_reencryption_complete_get_handle(packet);
    struct bt_hid_device_S *dev = get_dev_by_handle(h);
    if(!dev) return;
    uint8_t status = sm_event_reencryption_complete_get_status(packet);
    bt_stepped("ENCRYPTION", status);
    if(status == ERROR_CODE_SUCCESS) le_secured(dev);
    else if(status == ERROR_CODE_PIN_OR_KEY_MISSING && adding) {
      // it has forgotten the pairing: made anew
      bt_le_forget(dev);
      sm_request_pairing(h);
    } else {
      if(status == ERROR_CODE_PIN_OR_KEY_MISSING) {
        memcpy(le_stale, dev->bd_addr, 6);
        bt_stepped("ADD THE PAD AGAIN", -1);
      }
      bt_drop(dev);
      bt_release(dev);
      if(bt_phase == BT_CONNECTING) bt_failed(status);
    }
  } break;
  case SM_EVENT_IDENTITY_RESOLVING_SUCCEEDED: {
    bd_addr_t addr;
    sm_event_identity_resolving_succeeded_get_address(packet, addr);
    le_come_back(sm_event_identity_resolving_succeeded_get_addr_type(packet), addr);
  } break;
  default:
    break;
  }
}

// the radio's events that concern Low Energy links
static void bt_le_hci(uint8_t *packet) {
  switch(hci_event_packet_get_type(packet)) {
  case GAP_EVENT_ADVERTISING_REPORT:
    le_heard(packet);
    break;
  case HCI_EVENT_META_GAP: {
    if(hci_event_gap_meta_get_subevent_code(packet) !=
       GAP_SUBEVENT_LE_CONNECTION_COMPLETE) return;
    struct bt_hid_device_S *dev = le_dialled();
    bd_addr_t addr;
    gap_subevent_le_connection_complete_get_peer_address(packet, addr);
    uint8_t status = gap_subevent_le_connection_complete_get_status(packet);
    // (an attempt given up reports too, late: not this one's business)
    if(!dev || (status == ERROR_CODE_SUCCESS && memcmp(dev->bd_addr, addr, 6))) return;
    if(status == ERROR_CODE_UNKNOWN_CONNECTION_IDENTIFIER) return;   // cancelled
    bt_stepped("LINK", status);
    if(status != ERROR_CODE_SUCCESS) {
      bt_release(dev);
      if(bt_phase == BT_CONNECTING) bt_failed(status);
    } else {
      dev->handle = gap_subevent_le_connection_complete_get_connection_handle(packet);
      le_within(LE_SETUP_MS);
      sm_request_pairing(dev->handle);    // or the stored key, if paired
    }
    bt_le_rest();
  } break;
  case HCI_EVENT_DISCONNECTION_COMPLETE: {
    struct bt_hid_device_S *dev = get_dev_by_handle(
      hci_event_disconnection_complete_get_connection_handle(packet));
    if(dev) {
      bt_release(dev);
      if(bt_phase == BT_CONNECTED) bt_phase = BT_IDLE;
      else if(bt_phase == BT_CONNECTING) bt_failed(0);
      bt_count_remembered();
    }
    bt_le_rest();               // also after one that was given up
  } break;
  default:
    break;
  }
}

static void bt_le_init(void) {
  sm_init();
  sm_set_io_capabilities(IO_CAPABILITY_NO_INPUT_NO_OUTPUT);
  sm_set_authentication_requirements(SM_AUTHREQ_BONDING | SM_AUTHREQ_SECURE_CONNECTION);
  gatt_client_init();
  // a pad may ask who it is talking to
  static const char name[] = "MiSTle";
  att_db_util_init();
  att_db_util_add_service_uuid16(ORG_BLUETOOTH_SERVICE_GENERIC_ACCESS);
  att_db_util_add_characteristic_uuid16(ORG_BLUETOOTH_CHARACTERISTIC_GAP_DEVICE_NAME,
    ATT_PROPERTY_READ, ATT_SECURITY_NONE, ATT_SECURITY_NONE,
    (uint8_t*)name, sizeof(name) - 1);
  att_server_init(att_db_util_get_address(), NULL, NULL);
  hids_host_init(le_descriptor_storage, sizeof(le_descriptor_storage));
  le_security_registration.callback = &le_security;
  sm_add_event_handler(&le_security_registration);
}

static void bt_le_power_off(void) {
  btstack_run_loop_remove_timer(&le_timer);
  for(int i=0;i<MAX_BT_HID_DEVICES;i++)
    if(bt_hid_device[i].dev_state != DEV_UNUSED && bt_hid_device[i].le)
      bt_release(&bt_hid_device[i]);
  if(le_listening != LE_OFF) gap_stop_scan();
  le_listening = LE_OFF;
}

#ifdef ENABLE_BTSTACK_LOGGING
static void bt_log_reset(void) { }

static void bt_log_packet(uint8_t packet_type, uint8_t in, uint8_t *packet, uint16_t len) {
  UNUSED(packet_type);
  UNUSED(in);
  UNUSED(packet);
  UNUSED(len);  
}

static void bt_log_message(int log_level, const char * format, va_list argptr) {
  if(log_level == HCI_DUMP_LOG_LEVEL_ERROR)     printf("\033[1;31mBT ERR: ");
  else if(log_level == HCI_DUMP_LOG_LEVEL_INFO) printf("\033[1;36mBT INF: ");
  else                                          printf("\033[1;33mBT DBG: ");  
  vprintf(format, argptr);
  printf("\033[0m\n");
}

static hci_dump_t hci_dump_impl = {
  .reset = bt_log_reset,
  .log_packet = bt_log_packet,
  .log_message = bt_log_message
};
#endif // ENABLE_BTSTACK_LOGGING

void bluetooth_init(void) {
  bt_debugf("init");

  for(int i=0;i<MAX_BT_HID_DEVICES;i++) {
    bt_hid_device[i].dev_state = DEV_UNUSED;
    bt_hid_device[i].le = 0;
    bt_hid_device[i].handle = HCI_CON_HANDLE_INVALID;
  }

#ifdef ENABLE_BTSTACK_LOGGING
  hci_dump_init(&hci_dump_impl);
#endif
  
  // ============ setup bluetooth =============
  // Initialize L2CAP
  l2cap_init();

  gap_set_local_name("MiSTle FPGA Companion");

  // Initialize HID Host
  hid_host_init(hid_descriptor_storage, sizeof(hid_descriptor_storage));
  hid_host_register_packet_handler(packet_handler);
  
  // Allow sniff mode requests by HID device and support role switch
  gap_set_default_link_policy_settings(LM_LINK_POLICY_ENABLE_SNIFF_MODE | LM_LINK_POLICY_ENABLE_ROLE_SWITCH);
  
  // try to become master on incoming connections
  hci_set_master_slave_policy(HCI_ROLE_MASTER);
  
  // register for HCI events
  hci_event_callback_registration.callback = &packet_handler;
  hci_add_event_handler(&hci_event_callback_registration);

  // make discoverable to allow HID device to initiate connection
  gap_discoverable_control(1);
  gap_connectable_control(1);
  
  // ask for names along with the search results
  hci_set_inquiry_mode(INQUIRY_MODE_RSSI_AND_EIR);

  bt_le_init();

  // the radio is not switched on here: Wi-Fi and the server go first
  // (bluetooth_call_paired)
}

void bluetooth_run(void) {
  bt_debugf("entering main loop");
  
  // this loop will never terminate
  btstack_run_loop_execute();
}

static void bt_power_off(void *context) {
  UNUSED(context);
  btstack_run_loop_remove_timer(&bt_timer);
  btstack_run_loop_remove_timer(&bt_caller);
  gap_inquiry_stop();
  bt_le_power_off();
  hci_power_control(HCI_POWER_OFF);     // closes the connections first
}

static void bt_power_on(void *context) {
  UNUSED(context);
  bt_call_wanted = 1;                   // called once the stack is working
  hci_power_control(HCI_POWER_ON);
}

// after bluetooth_stop(): the paired devices are called again
void bluetooth_start(void) {
  static btstack_context_callback_registration_t request;
  if(hci_get_state() != HCI_STATE_OFF) return;
  request.callback = bt_power_on;
  btstack_run_loop_execute_on_main_thread(&request);
}

void bluetooth_stop(void) {
  static btstack_context_callback_registration_t request;
  if(hci_get_state() == HCI_STATE_OFF) return;
  request.callback = bt_power_off;
  btstack_run_loop_execute_on_main_thread(&request);
  for(int i = 0; i < 150 && hci_get_state() != HCI_STATE_OFF; i++)
    vTaskDelay(pdMS_TO_TICKS(10));
}
