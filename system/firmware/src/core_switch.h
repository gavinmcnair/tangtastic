/*
  core_switch.h

  Changing the core without restarting the system software.

  One long lived task, the session task (main.c), runs a "core session": start,
  serve, tear down. A change is a request to that task. It waits until every
  other task has left the session, tears it down, loads the core and starts the
  next session. When that cannot be completed the system restarts, as it always
  did.

  Other tasks hold the session with sw_enter()/sw_leave() around each piece of
  work that touches the running core or the state read from it, and never block
  waiting for a change while they hold it.

  No platform code here: sw_platform_t supplies the machine, and the Mac test
  (system/tests/core_switch) stands in for it.
*/
#ifndef CORE_SWITCH_H
#define CORE_SWITCH_H

#include <stdbool.h>
#include <stdint.h>

typedef enum {
  SW_LOAD_HTTP,         // url
  SW_LOAD_STAGED,       // the copy in flash; url if that fails
  SW_LOAD_FILE,         // a file chosen by hand (path)
  SW_LOAD_FLASH,        // the FPGA restarts from its own flash; url if that fails
  SW_WRITE_MENU,        // the staged menu is written into the FPGA's flash, which
                        // then starts it; without that, the staged copy or url
  SW_LOAD_NONE          // the FPGA was reloaded by someone else
} sw_kind_t;

#define SW_URL  256      // as the launcher builds them
#define SW_PATH 300

typedef struct {
  sw_kind_t kind;
  bool must_answer;     // a system started from the menu: a silent one is wrong
  uint32_t size;        // of the staged core
  uint32_t crc, head, build;   // SW_WRITE_MENU: of the image, of the flash's
                        // first bytes now, the image's build number
  char key[160];        // which core is staged (core_store.h)
  char url[SW_URL];
  char path[SW_PATH];
} sw_request_t;

typedef enum {
  SW_TRY_FIRST,         // as usual
  SW_TRY_SLOW,          // once more, the slow and proven way
  SW_TRY_SERVER         // the same core from the server
} sw_try_t;

typedef enum {
  SW_OK,
  SW_WHY_BUSY,          // a task did not leave the session in time
  SW_WHY_LOAD,          // no attempt loaded the core
  SW_WHY_SILENT         // the loaded core does not answer
} sw_why_t;

// how long the tasks have to leave the session
#define SW_LEAVE_MS 30000

typedef struct {
  void (*lock)(void);           // a short critical section
  void (*unlock)(void);
  void (*wake)(void);           // tell the session task a request waits
  // everything below is called only by the session task, from sw_run()
  void (*guard)(bool on);       // the watchdog over a change
  void (*feed)(void);
  void (*serve)(int ms);        // wait a little, serving the old core meanwhile
  // the request has been taken up; called before anything else is done
  void (*begin)(const sw_request_t *request);
  void (*close)(void);          // drop the session; core link and USB task stop
  bool (*link_suspect)(void);   // the link to the FPGA may have been lost
  bool (*link_restart)(void);   // bring it up afresh; false: it did not come back
  bool (*load)(const sw_request_t *request, sw_try_t attempt);
  bool (*open)(void);           // start the new core's session
  void (*done)(void);           // the new session is running
  // last resort; does not return on the machine
  void (*restart)(const sw_request_t *request, sw_why_t why);
} sw_platform_t;

#ifdef ENABLE_CORE_SWITCH
void sw_init(const sw_platform_t *platform);
// true: every change restarts the system, as before. sw_enter() then always
// succeeds and sw_request() refuses everything.
void sw_set_legacy(bool legacy);
bool sw_legacy(void);

// holding the session; may be nested. False while there is none.
bool sw_enter(void);
void sw_leave(void);
// counts the changes: work noted under an earlier number is stale
unsigned sw_generation(void);

// Asks for a change. False if one is under way already, or there is no
// session yet. May be called while holding the session.
bool sw_request(const sw_request_t *request);
// a change has been asked for and its session is not yet running
bool sw_pending(void);

// the session task: the first session is running
void sw_opened(void);
// the session task: carries out the waiting request, if there is one
void sw_run(void);
#else
static inline bool sw_legacy(void) { return true; }
static inline bool sw_enter(void) { return true; }
static inline void sw_leave(void) {}
static inline unsigned sw_generation(void) { return 0; }
static inline bool sw_request(const sw_request_t *request) { (void)request; return false; }
static inline bool sw_pending(void) { return false; }
#endif

#endif // CORE_SWITCH_H
