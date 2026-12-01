// see session.h and core_switch.h
#include <stdio.h>
#include <string.h>

#include <FreeRTOS.h>
#include <task.h>
#include <ff.h>

#include "session.h"
#include "config.h"
#include "sdc.h"
#include "sysctrl.h"
#include "inifile.h"
#include "menu.h"
#include "hid.h"
#include "at_wifi.h"
#include "gowin.h"
#include "debug.h"

// The request in the old way: the tasks are deleted, the core is loaded and the
// system restarts.
static void change_with_restart(const sw_request_t *r) {
  static sw_request_t kept;     // the task that asked may be deleted below
  kept = *r;
#ifdef ENABLE_CORE_STORE
  menu_note_request(&kept, false);
#endif
  switch(kept.kind) {
  case SW_LOAD_HTTP:
    mcu_hw_upload_core_http(kept.url);
    break;
#ifdef ENABLE_CORE_STORE
  case SW_LOAD_STAGED: {
    cs_io_t io = {0};
    if(mcu_hw_core_store_flash(&io))
      mcu_hw_upload_core_staged(cs_data(&io), kept.size, kept.url);
    mcu_hw_upload_core_http(kept.url);
  } break;
#endif
  case SW_LOAD_FILE:
    mcu_hw_upload_core(kept.path);
    break;
  case SW_LOAD_FLASH:
    mcu_hw_restart_loader(kept.url);
    break;
  default:
    mcu_hw_reset();
    break;
  }
}

bool core_change(const sw_request_t *request) {
  if(!sw_legacy()) return sw_request(request);
  change_with_restart(request);
  return true;
}

void core_change_file(const char *path) {
  sw_request_t r = { .kind = SW_LOAD_FILE };
  if(strlen(path) >= sizeof(r.path)) return;
  strcpy(r.path, path);
  core_change(&r);
}

#ifdef ENABLE_CORE_SWITCH

extern TaskHandle_t com_task_handle;

// Kept over a restart (not over a power cycle): why the last change that needed
// one did, so that it can be seen afterwards.
#define NOTE_MAGIC 0x53455331u
typedef struct {
  uint32_t magic;
  uint32_t changing;            // set while a change is under way
  uint32_t restarts;            // changes that ended in a restart
  uint32_t why;                 // of the last: sw_why_t, or WHY_HUNG
} note_t;
#define WHY_HUNG 4
static note_t __uninitialized_ram(note);

static unsigned changes;        // completed without a restart
// how the changes went, for finding out what the machine needed
static unsigned link_restarts, link_failures, second_tries;
// free memory as the menu's session starts: the same core each time, so a fall
// from the first to the latest is memory lost
static unsigned menu_free_first, menu_free_last;

static const char *why_text(uint32_t why) {
  switch(why) {
  case SW_WHY_BUSY:   return "SOMETHING WAS STILL BUSY";
  case SW_WHY_LOAD:   return "THE SYSTEM DID NOT LOAD";
  case SW_WHY_SILENT: return "THE SYSTEM DID NOT ANSWER";
  case WHY_HUNG:      return "THE SOFTWARE STOPPED";
  }
  return "UNKNOWN";
}

static void port_lock(void) { taskENTER_CRITICAL(); }
static void port_unlock(void) { taskEXIT_CRITICAL(); }

static void port_wake(void) {
  // From the request on, not only from when it is taken up: nothing else starts
  // meanwhile, so a session task that never gets to it must not leave the
  // machine like that.
  mcu_hw_guard(true);
  if(com_task_handle) xTaskNotifyGive(com_task_handle);
}

static void port_serve(int ms) {
  mcu_hw_irq_ack();
  if(ulTaskNotifyTake(pdTRUE, pdMS_TO_TICKS(ms)))
    sys_handle_interrupts(sys_irq_ctrl(0xff), true);
}

static void port_begin(const sw_request_t *r) {
  note.changing = 1;
#ifdef ENABLE_CORE_STORE
  // Until the core is in: should the machine restart, for whatever reason, the
  // staged core is loaded as it comes up, the old way.
  if(r->kind == SW_LOAD_STAGED) menu_staged_arm(r);
  // loaded by someone else: whatever it is, it is not known to be a menu
  if(r->kind == SW_LOAD_NONE) menu_note_request(r, false);
#else
  (void)r;
#endif
}

static void port_close(void) {
  // while the old core still answers
  menu_session_close();         // on screen menu, its timers and variables
  hid_session_reset();
  mcu_hw_hid_session_reset();
  mcu_hw_tcp_close();
  at_wifi_session_reset();
  sdc_session_close();          // keeps the card locked until the next session
  mcu_hw_core_link(false);
  inifile_session_reset();
  config_free();
  if(!mcu_hw_usb_park()) {
    gowin_jtag_log("change: the USB task did not stop");
    note.restarts++;
    note.why = SW_WHY_BUSY;
    note.changing = 0;
    mcu_hw_reset();
  }
}

static bool port_open(void) {
#ifdef ENABLE_CORE_STORE
  menu_staged_disarm();         // the core is in: a restart must not load it again
#endif
  mcu_hw_usb_resume();
  // after a load the core used to have the time of a restart to get going
  vTaskDelay(pdMS_TO_TICKS(300));
  mcu_hw_core_link(true);
  // whatever woke this task belonged to the old core
  ulTaskNotifyTake(pdTRUE, 0);
  mcu_hw_guard_feed();
  return core_session_start();
}

static void port_done(void) {
  changes++;
  note.changing = 0;
  unsigned now = (unsigned)xPortGetFreeHeapSize();
  if(menu_loader_core()) {
    menu_free_last = now;
    if(!menu_free_first) menu_free_first = now;
  }
  gowin_jtag_log("change %u done, %u bytes free", changes, now);
  gowin_jtag_log("link restarts %u, loads tried again %u", link_restarts, second_tries);
  debugf("Core change %u done, %u bytes free (lowest %u)", changes,
         now, (unsigned)xPortGetMinimumEverFreeHeapSize());
}

static bool port_link_restart(void) {
  bool back = mcu_hw_link_restart();
  if(back) link_restarts++;
  else link_failures++;
  return back;
}

static bool port_load(const sw_request_t *r, sw_try_t attempt) {
  if(attempt != SW_TRY_FIRST) second_tries++;
  return mcu_hw_core_load(r, attempt);
}

static void port_restart(const sw_request_t *r, sw_why_t why) {
  note.restarts++;
  note.why = why;
  note.changing = 0;
  debugf("Core change failed (%s): restarting", why_text(why));
#ifdef ENABLE_CORE_STORE
  // what the FPGA will be running after this is anybody's guess
  menu_note_load(MU_FROM_ELSEWHERE, NULL);
#endif
  gowin_jtag_log("change failed: %s", why_text(why));
#ifdef ENABLE_CORE_STORE
  if(why == SW_WHY_SILENT) {
    menu_staged_disarm();
    // a system from the menu that says nothing: back to the menu in flash
    if(r->must_answer) gowin_forget_load();
  }
#endif
  mcu_hw_reset();
}

static const sw_platform_t platform = {
  .lock = port_lock,
  .unlock = port_unlock,
  .wake = port_wake,
  .guard = mcu_hw_guard,
  .feed = mcu_hw_guard_feed,
  .serve = port_serve,
  .begin = port_begin,
  .close = port_close,
  .link_suspect = mcu_hw_link_suspect,
  .link_restart = port_link_restart,
  .load = port_load,
  .open = port_open,
  .done = port_done,
  .restart = port_restart,
};

void session_init(void) {
  if(note.magic != NOTE_MAGIC) {
    memset(&note, 0, sizeof(note));
    note.magic = NOTE_MAGIC;
  } else if(note.changing) {
    // restarted in the middle of a change, by the watchdog or a fault
    note.changing = 0;
    note.restarts++;
    note.why = WHY_HUNG;
  }
  sw_init(&platform);
#ifdef CORE_CHANGE_RESTARTS
  sw_set_legacy(true);
#endif
}

void session_read_setting(void) {
#ifndef CORE_CHANGE_RESTARTS
  FILINFO info;
  sdc_lock();
  bool old_way = f_stat(RESTART_ON_CHANGE_FILE, &info) == FR_OK;
  sdc_unlock();
  sw_set_legacy(old_way);
#endif
}

bool session_report(int line, char *to, size_t size) {
  switch(line) {
  case 0:
    if(sw_legacy()) snprintf(to, size, "EVERY CHANGE OF SYSTEM RESTARTS");
    else snprintf(to, size, "CHANGES WITHOUT A RESTART: %u", changes);
    return true;
  case 1:
    snprintf(to, size, "MENU MEMORY: %u, FIRST: %u, LOW: %u", menu_free_last,
             menu_free_first, (unsigned)xPortGetMinimumEverFreeHeapSize());
    return true;
  case 2:
    snprintf(to, size, "RUNNING FOR %u MINUTES",
             (unsigned)(xTaskGetTickCount() / configTICK_RATE_HZ / 60));
    return true;
  case 3:
    snprintf(to, size, "LINK RESTARTS %u, FAILED %u, SECOND TRIES %u",
             link_restarts, link_failures, second_tries);
    return true;
  case 4:
    if(!note.restarts) return false;
    snprintf(to, size, "RESTARTS %u, LAST: %s", (unsigned)note.restarts,
             why_text(note.why));
    return true;
  }
  return false;
}

#endif // ENABLE_CORE_SWITCH
