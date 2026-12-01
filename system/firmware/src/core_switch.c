// see core_switch.h
#include <stddef.h>
#include "core_switch.h"

static const sw_platform_t *p;
static bool legacy;
static bool running;            // there is a session to hold
static bool pending;            // a change is asked for or under way
static unsigned users;
static unsigned generation;
static sw_request_t wanted;

void sw_init(const sw_platform_t *platform) {
  p = platform;
  legacy = running = pending = false;
  users = generation = 0;
}

void sw_set_legacy(bool on) { legacy = on; }
bool sw_legacy(void) { return legacy; }

bool sw_enter(void) {
  if(!p) return true;
  p->lock();
  // nobody new once a change waits, or it might never come to its turn
  bool ok = legacy || (running && !pending);
  if(ok) users++;
  p->unlock();
  return ok;
}

void sw_leave(void) {
  if(!p) return;
  p->lock();
  if(users) users--;
  p->unlock();
}

unsigned sw_generation(void) { return generation; }

bool sw_pending(void) { return pending; }

bool sw_request(const sw_request_t *request) {
  if(!p) return false;
  p->lock();
  bool ok = !legacy && running && !pending;
  if(ok) {
    wanted = *request;
    pending = true;
    generation++;
  }
  p->unlock();
  if(ok) p->wake();
  return ok;
}

void sw_opened(void) {
  p->lock();
  running = true;
  p->unlock();
}

static unsigned holders(void) {
  p->lock();
  unsigned n = users;
  p->unlock();
  return n;
}

static bool relink(void) {
  bool back = p->link_restart();
  p->feed();
  return back;
}

static bool load(void) {
  if(wanted.kind == SW_LOAD_NONE) return true;
  // after writing flash the link is known to go: not worth failing a load for.
  // A link that does not come back ends the matter: nothing can be loaded, and
  // the sooner the restart the better.
  if(p->link_suspect() && !relink()) return false;
  if(p->load(&wanted, SW_TRY_FIRST)) return true;
  p->feed();
  if(!relink()) return false;
  if(p->load(&wanted, SW_TRY_SLOW)) return true;
  p->feed();
  if((wanted.kind == SW_LOAD_STAGED || wanted.kind == SW_LOAD_FLASH ||
      wanted.kind == SW_WRITE_MENU) && wanted.url[0]) {
    if(!relink()) return false;
    if(p->load(&wanted, SW_TRY_SERVER)) return true;
  }
  return false;
}

// The change failed. On the machine restart() does not return; in the test it
// does, and the state is left as after a restart: no session, nothing pending.
static void give_up(sw_why_t why) {
  p->restart(&wanted, why);
  p->lock();
  running = pending = false;
  users = 0;
  p->unlock();
}

void sw_run(void) {
  if(!p || !pending) return;
  p->guard(true);
  p->begin(&wanted);

  // the tasks at work finish what they are doing; no new work starts
  for(int waited = 0; holders(); waited += 10) {
    if(waited >= SW_LEAVE_MS) {
      give_up(SW_WHY_BUSY);
      return;
    }
    p->serve(10);
    p->feed();
  }

  p->lock();
  running = false;
  p->unlock();
  p->close();
  p->feed();

  if(!load()) {
    give_up(SW_WHY_LOAD);
    return;
  }
  p->feed();

  if(!p->open()) {
    give_up(SW_WHY_SILENT);
    return;
  }

  p->lock();
  running = true;
  pending = false;
  p->unlock();
  p->done();
  p->guard(false);
}
