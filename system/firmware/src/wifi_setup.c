// see wifi_setup.h
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include "wifi_setup.h"
#include "loader_proto.h"

// actions
#define A_RESCAN    11
#define A_CLOSE     12
#define A_CONNECT   13
#define A_ERASE     LP_KEY_ERASE
#define A_ENTRY     15      // the line being typed
#define A_NETWORK   100     // + 0..WS_NETWORKS-1
#define A_CHAR      LP_KEY_CHARACTER

// the page is asked for again about once a second while it is shown
#define SHOWN_MS    3000

static const ws_platform_t *platform;
static enum { OFF, LIST, PASSWORD, CONNECTING, DONE } state;
static struct { char name[WS_SSID]; int strength; } network[WS_NETWORKS];
static volatile int networks;
static char ssid[WS_SSID], pass[WS_PASS];
static const char *message = "";
static uint32_t shown_at;
static bool rejoining;          // connecting to what is known, nothing typed

void ws_init(const ws_platform_t *p) {
  platform = p;
  state = OFF;
  networks = 0;
  ssid[0] = pass[0] = 0;
  message = "";
  rejoining = false;
}

void ws_reset(void) {
  if(platform) ws_init(platform);
}

void ws_found(const uint8_t *name, int length, int strength) {
  if(length <= 0 || length >= WS_SSID || !name[0]) return;     // hidden
  int n = networks, i = 0;
  while(i < n && ((int)strlen(network[i].name) != length ||
                  memcmp(network[i].name, name, length))) i++;
  if(i < n) {                           // another point of the same network
    if(strength > network[i].strength) network[i].strength = strength;
    return;
  }
  if(n == WS_NETWORKS) {                // full: drop the weakest
    int weak = 0;
    for(int k = 1; k < n; k++)
      if(network[k].strength < network[weak].strength) weak = k;
    if(network[weak].strength >= strength) return;
    i = weak;
  }
  memcpy(network[i].name, name, length);
  network[i].name[length] = 0;
  network[i].strength = strength;
  if(i == n) networks = n + 1;
}

static void search(void) {
  state = LIST;
  networks = 0;
  platform->scan_start();
}

static void act(uint8_t action) {
  if(action == WS_OPEN || action == A_RESCAN) {
    if(state != CONNECTING) search();
  } else if(action == A_CLOSE) {
    if(state != CONNECTING) state = OFF;
  } else if(action == WS_DISCONNECT) {
    if(state != CONNECTING) { state = OFF; platform->disconnect(); }
  } else if(action == WS_RECONNECT) {
    if(state != CONNECTING) {
      state = CONNECTING;
      rejoining = true;
      platform->rejoin_start();
    }
  } else if(action == WS_FORGET) {
    char name[WS_SSID];
    if(state != CONNECTING && platform->known(name)) {
      if(!strcmp(ssid, name)) ssid[0] = pass[0] = 0;
      state = OFF;
      if(!platform->forget(name)) {
        message = "IT COULD NOT BE SAVED ON THE CARD";
        state = DONE;
        rejoining = true;
      }
    }
  } else if(state == LIST && action >= A_NETWORK && action < A_NETWORK + networks) {
    const char *chosen = network[action - A_NETWORK].name;
    if(strcmp(ssid, chosen)) pass[0] = 0;   // keep it for the same network
    strcpy(ssid, chosen);
    message = "";
    state = PASSWORD;
  } else if(state == PASSWORD) {
    if(action == A_ERASE) ws_erase();
    else if(action >= A_CHAR && action < A_CHAR + 95) ws_type((char)(32 + action - A_CHAR));
    else if(action == A_CONNECT) {
      size_t n = strlen(pass);
      if(n < 8) message = "A PASSWORD HAS AT LEAST 8 CHARACTERS";
      else if(strchr(pass, ';') || strchr(ssid, ';'))
        message = "A SEMICOLON CANNOT BE SAVED YET";
      else if(pass[0] == ' ' || pass[n-1] == ' ')
        message = "NO SPACE AT EITHER END";
      else {
        message = "";
        state = CONNECTING;
        rejoining = false;
        platform->connect_start(ssid, pass);
      }
    }
  }
}

bool ws_page(ls_line_t line, void *context, uint8_t action) {
  static char text[100];
  uint32_t now = platform->now_ms();
  // opened afresh from the settings: start from the beginning
  if(!action && state != CONNECTING && now - shown_at > SHOWN_MS) state = OFF;
  shown_at = now;
  if(action) act(action);
  if(state == CONNECTING) {
    int result = platform->connect_state();
    if(rejoining) {
      if(result > 0) state = OFF;
      else if(result < 0) { message = "COULD NOT CONNECT"; state = DONE; }
    } else if(result > 0) {
      message = platform->save(ssid, pass) ? "SAVED ON THE SD CARD"
                                           : "BUT IT COULD NOT BE SAVED ON THE CARD";
      state = DONE;
    } else if(result < 0) {
      message = "COULD NOT CONNECT: CHECK THE PASSWORD";
      state = PASSWORD;
    }
  }
#define TEXT(...) do { snprintf(text, sizeof(text), __VA_ARGS__); \
    line(context, LP_LINE_TEXT, 0, text); } while(0)
#define CHOICE(a, ...) do { snprintf(text, sizeof(text), __VA_ARGS__); \
    line(context, LP_LINE_ACTION, (a), text); } while(0)
#define LIVE() line(context, LP_LINE_LIVE, 0, "")
  switch(state) {
  case OFF:
    return false;
  case LIST: {
    bool busy = platform->scanning();
    TEXT("%s", busy ? "SEARCHING FOR NETWORKS..."
                    : networks ? "CHOOSE A NETWORK" : "NO NETWORK WAS FOUND");
    for(int i = 0; i < networks; i++)
      CHOICE(A_NETWORK + i, "%s  %s", network[i].name,
             network[i].strength > -60 ? "(STRONG)" :
             network[i].strength > -75 ? "(GOOD)" : "(WEAK)");
    TEXT(" ");
    CHOICE(A_RESCAN, "SEARCH AGAIN");
    CHOICE(A_CLOSE, "CANCEL");
    LIVE();
  } break;
  case PASSWORD: {
    TEXT("NETWORK: %s", ssid);
    // the end of a long one: it is typed on one line
    size_t n = strlen(pass);
    line(context, LP_LINE_ENTRY, A_ENTRY, n > 30 ? pass + n - 30 : pass);
    TEXT("%s", message[0] ? message : " ");
    CHOICE(A_CONNECT, "CONNECT");
    CHOICE(WS_OPEN, "CHOOSE ANOTHER NETWORK");
    LIVE();
  } break;
  case CONNECTING:
    if(rejoining) TEXT("CONNECTING...");
    else TEXT("CONNECTING TO %s...", ssid);
    TEXT("THIS CAN TAKE HALF A MINUTE");
    LIVE();
    break;
  case DONE:
    if(!rejoining) TEXT("CONNECTED TO %s", ssid);
    TEXT("%s", message);
    CHOICE(A_CLOSE, "DONE");
    break;
  }
  return true;
#undef TEXT
#undef CHOICE
#undef LIVE
}

void ws_leave(const ws_radio_t *radio) {
  radio->leave();
  for(int waited = 0; waited < WS_LEAVE_MS && !radio->gone(); waited += 10)
    radio->wait_ms(10);
  radio->wait_ms(WS_SETTLE_MS);
  radio->drop();
}

void ws_choices(ls_line_t line, void *context) {
  static char text[100];
  char name[WS_SSID];
  line(context, LP_LINE_ACTION, WS_OPEN, "CHOOSE THE WI-FI NETWORK");
  if(!platform) return;
  if(platform->off())
    line(context, LP_LINE_ACTION, WS_RECONNECT, "CONNECT AGAIN");
  else if(platform->connected())
    line(context, LP_LINE_ACTION, WS_DISCONNECT, "DISCONNECT");
  if(platform->known(name)) {
    snprintf(text, sizeof(text), "FORGET %s (HOLD)", name);
    line(context, LP_LINE_HOLD, WS_FORGET, text);
  }
}

bool ws_typing(void) {
  return platform && state == PASSWORD && platform->now_ms() - shown_at <= SHOWN_MS;
}

void ws_type(char c) {
  size_t n = strlen(pass);
  if(state != PASSWORD || c < 32 || c > 126 || n >= WS_PASS - 1) return;
  pass[n] = c;
  pass[n+1] = 0;
  message = "";
}

void ws_erase(void) {
  size_t n = strlen(pass);
  if(state == PASSWORD && n) pass[n-1] = 0;
  message = "";
}

void ws_enter(void) {
  if(state == PASSWORD) act(A_CONNECT);
}

bool ws_config_text(const char *old, const char *name, const char *key,
                    char *to, size_t size) {
  size_t used = 0;
  bool inside = false;
  for(const char *p = old; *p; ) {
    const char *end = strchr(p, '\n');
    size_t n = end ? (size_t)(end - p) + 1 : strlen(p);
    const char *s = p;
    while(s < p + n && (*s == ' ' || *s == '\t')) s++;
    if(*s == '[') inside = !strncasecmp(s, "[wifi]", 6);
    if(!inside) {
      if(used + n + 2 > size) return false;
      memcpy(to + used, p, n);
      used += n;
      if(!end) to[used++] = '\n';
    }
    p += n;
  }
  int more = snprintf(to + used, size - used, "[wifi]\nssid=%s\npass=%s\n", name, key);
  return more > 0 && (size_t)more < size - used;
}

bool ws_config_ssid(const char *text, char *ssid) {
  bool inside = false, found = false;
  for(const char *p = text; *p; ) {
    const char *end = strchr(p, '\n'), *s = p;
    size_t n = end ? (size_t)(end - p) : strlen(p);
    const char *stop = p + n;
    while(s < stop && (*s == ' ' || *s == '\t')) s++;
    if(*s == '[') inside = !strncasecmp(s, "[wifi]", 6);
    else if(inside && !strncasecmp(s, "ssid", 4)) {
      for(s += 4; s < stop && (*s == ' ' || *s == '\t'); s++) ;
      if(s < stop && *s == '=') {
        for(s++; s < stop && (*s == ' ' || *s == '\t'); s++) ;
        while(stop > s && (stop[-1] == ' ' || stop[-1] == '\t' || stop[-1] == '\r'))
          stop--;
        size_t length = (size_t)(stop - s);
        if(length && length < WS_SSID) {
          memcpy(ssid, s, length);
          ssid[length] = 0;
          found = true;
        }
      }
    }
    p += n + (end ? 1 : 0);
  }
  return found;
}

bool ws_config_without(const char *old, const char *ssid, char *to, size_t size) {
  char named[WS_SSID];
  bool drop = ws_config_ssid(old, named) && !strcmp(named, ssid), inside = false;
  size_t used = 0;
  for(const char *p = old; *p; ) {
    const char *end = strchr(p, '\n');
    size_t n = end ? (size_t)(end - p) + 1 : strlen(p);
    const char *s = p;
    while(s < p + n && (*s == ' ' || *s == '\t')) s++;
    if(*s == '[') inside = !strncasecmp(s, "[wifi]", 6);
    if(!drop || !inside) {
      if(used + n + 1 > size) return false;
      memcpy(to + used, p, n);
      used += n;
    }
    p += n;
  }
  if(used >= size) return false;
  to[used] = 0;
  return true;
}

bool ws_listed(const char *list, const char *ssid) {
  size_t want = strlen(ssid);
  for(const char *p = list; *p; ) {
    const char *end = strchr(p, '\n');
    size_t n = end ? (size_t)(end - p) : strlen(p), name = n;
    if(name && p[name-1] == '\r') name--;
    if(name == want && !memcmp(p, ssid, want)) return true;
    p += n + (end ? 1 : 0);
  }
  return false;
}

bool ws_list_change(const char *old, const char *ssid, bool add,
                    char *to, size_t size) {
  size_t used = 0, want = strlen(ssid);
  for(const char *p = old; *p; ) {
    const char *end = strchr(p, '\n');
    size_t n = end ? (size_t)(end - p) : strlen(p), name = n;
    if(name && p[name-1] == '\r') name--;
    if(name && !(name == want && !memcmp(p, ssid, want))) {
      if(used + name + 2 > size) return false;
      memcpy(to + used, p, name);
      used += name;
      to[used++] = '\n';
    }
    p += n + (end ? 1 : 0);
  }
  if(add) {
    if(used + want + 2 > size) return false;
    memcpy(to + used, ssid, want);
    used += want;
    to[used++] = '\n';
  }
  if(used >= size) return false;
  to[used] = 0;
  return true;
}
