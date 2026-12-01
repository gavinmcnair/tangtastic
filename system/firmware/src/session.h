/*
  session.h

  The machine's side of core_switch.h: how the rest of the firmware asks for
  another core, and the hardware steps of a change.
*/
#ifndef SESSION_H
#define SESSION_H

#include <stdbool.h>
#include <stddef.h>
#include "core_switch.h"
#include "mcu_hw.h"

#ifdef ENABLE_CORE_SWITCH
// a file on the card that, if there, keeps the old behaviour: every change of
// core restarts the system
#define RESTART_ON_CHANGE_FILE "/sd/_restart_on_change"

// before any task is started
void session_init(void);
// a core session has been started and the card is readable: reads the setting
void session_read_setting(void);
// Lines about changes of core and memory, for the About page. False once "line"
// (from 0) is past the last.
bool session_report(int line, char *to, size_t size);
#endif

#if defined(PICO_RP2040) || defined(PICO_RP2350)
// Asks for another core. With restarts on every change this does not return.
// False: refused, one is under way already.
bool core_change(const sw_request_t *request);
// a core file chosen by hand
void core_change_file(const char *path);
#else
static inline void core_change_file(const char *path) {
  mcu_hw_upload_core((char *)path);
}
#endif

// main.c: starts a session with the core that is in the FPGA now. False if it
// does not answer.
bool core_session_start(void);

#endif // SESSION_H
