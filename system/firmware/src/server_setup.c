// see server_setup.h
#include <stdio.h>
#include <string.h>
#include <strings.h>
#include "server_setup.h"
#include "loader_proto.h"

// the page is asked for again about once a second while it is shown
#define SHOWN_MS    3000

static const ss_platform_t *platform;
static char built_in[SS_URL], url[SS_URL], user[SS_USER], pass[SS_PASS];
static enum { OFF, VIEW, EDIT } state;
static uint8_t field;                 // SS_ADDRESS, SS_USERNAME, SS_PASSWORD
static char typed[SS_URL];
static const char *message = "";
static uint32_t shown_at;

const char *ss_url(void) { return url; }
const char *ss_user(void) { return user; }
const char *ss_password(void) { return pass; }

void ss_init(const ss_platform_t *p, const char *built_in_url) {
  platform = p;
  snprintf(built_in, sizeof(built_in), "%s", built_in_url);
  strcpy(url, built_in);
  user[0] = pass[0] = typed[0] = 0;
  state = OFF;
  message = "";
}

const char *ss_address(const char *text, char *to, size_t size) {
  while(*text == ' ') text++;
  size_t n = strlen(text);
  while(n && text[n-1] == ' ') n--;
  const char *way = "https://";
  if(!strncasecmp(text, "https://", 8)) { text += 8; n -= 8; }
  else if(!strncasecmp(text, "http://", 7)) { way = "http://"; text += 7; n -= 7; }
  else if(strstr(text, "://")) return "ONLY HTTP AND HTTPS ADDRESSES";
  if(!n || text[0] == '/' || text[0] == ':') return "THE ADDRESS HAS NO NAME";
  bool path = false, port = false;
  unsigned number = 0, digits = 0;
  for(size_t i = 0; i < n; i++) {
    char c = text[i];
    if(c <= ' ' || c > '~') return "NO SPACES IN AN ADDRESS";
    if(c == '?' || c == '#') return "NO ? OR # IN AN ADDRESS";
    if(c == '@') return "TYPE THE USER NAME ON ITS OWN";
    if(path) continue;
    if(c == '/') path = true;
    else if(c == ':') {
      if(port) return "THE PORT IS NOT A NUMBER";
      port = true;
    } else if(port) {
      if(c < '0' || c > '9') return "THE PORT IS NOT A NUMBER";
      number = number * 10 + (unsigned)(c - '0');
      if(++digits > 5) return "THE PORT IS NOT A NUMBER";
    }
  }
  if(port && (!digits || !number || number > 65535)) return "THE PORT IS NOT A NUMBER";
  int more = snprintf(to, size, "%s%.*s%s", way, (int)n, text,
                      text[n-1] == '/' ? "" : "/");
  return more > 0 && (size_t)more < size ? NULL : "THE ADDRESS IS TOO LONG";
}

// the name and port of an address: what a password belongs to
static void host_of(const char *address, char *to, size_t size) {
  const char *p = strstr(address, "://");
  p = p ? p + 3 : address;
  size_t n = strcspn(p, "/");
  if(n >= size) n = size - 1;
  memcpy(to, p, n);
  to[n] = 0;
}

void ss_load(const char *text) {
  strcpy(url, built_in);
  user[0] = pass[0] = 0;
  bool refused = false;
  for(const char *p = text; *p; ) {
    const char *end = strchr(p, '\n');
    size_t n = end ? (size_t)(end - p) : strlen(p), length = n;
    if(length && p[length-1] == '\r') length--;
    char value[SS_URL];
    if(length >= 4 && !strncasecmp(p, "url=", 4)) {
      char whole[SS_URL];
      size_t some = length - 4 < sizeof(value) ? length - 4 : 0;
      memcpy(value, p + 4, some);
      value[some] = 0;
      if(!ss_address(value, whole, sizeof(whole))) strcpy(url, whole);
      else refused = true;
    } else if(length >= 5 && !strncasecmp(p, "user=", 5) && length - 5 < SS_USER) {
      memcpy(user, p + 5, length - 5);
      user[length - 5] = 0;
    } else if(length >= 5 && !strncasecmp(p, "pass=", 5) && length - 5 < SS_PASS) {
      memcpy(pass, p + 5, length - 5);
      pass[length - 5] = 0;
    }
    p += n + (end ? 1 : 0);
  }
  // a login written for an address that will not do goes to no other
  if(refused) user[0] = pass[0] = 0;
}

// kept on the card and put into use
static void keep(void) {
  static char text[SS_FILE];
  if(!strcmp(url, built_in) && !user[0] && !pass[0]) text[0] = 0;
  else snprintf(text, sizeof(text), "url=%s\nuser=%s\npass=%s\n", url, user, pass);
  if(!platform->save(text)) message = "IT COULD NOT BE SAVED ON THE CARD";
  platform->apply();
}

static void save(void) {
  message = "";
  if(field == SS_ADDRESS) {
    char whole[SS_URL];
    const char *why = ss_address(typed, whole, sizeof(whole));
    if(why) { message = why; return; }
    char before[SS_URL], after[SS_URL];
    host_of(url, before, sizeof(before));
    host_of(whole, after, sizeof(after));
    // another server is not told this one's password
    bool forgotten = pass[0] && strcasecmp(before, after);
    if(forgotten) pass[0] = 0;
    strcpy(url, whole);
    state = VIEW;
    keep();
    if(forgotten && !message[0]) message = "ANOTHER SERVER: TYPE ITS PASSWORD";
  } else if(field == SS_USERNAME) {
    if(strchr(typed, ':')) { message = "NO : IN A USER NAME"; return; }
    if(strlen(typed) >= SS_USER) { message = "THE USER NAME IS TOO LONG"; return; }
    strcpy(user, typed);
    state = VIEW;
    keep();
  } else {
    if(strlen(typed) >= SS_PASS) { message = "THE PASSWORD IS TOO LONG"; return; }
    strcpy(pass, typed);
    state = VIEW;
    keep();
  }
  if(state == VIEW) memset(typed, 0, sizeof(typed));
}

static size_t longest(void) {
  return field == SS_ADDRESS ? SS_URL - 2 : field == SS_USERNAME ? SS_USER - 1
         : SS_PASS - 1;
}

void ss_type(char c) {
  size_t n = strlen(typed);
  if(state != EDIT || c < 32 || c > 126 || n >= longest()) return;
  typed[n] = c;
  typed[n+1] = 0;
  message = "";
}

static void erase(void) {
  size_t n = strlen(typed);
  if(state == EDIT && n) typed[n-1] = 0;
  message = "";
}

static void edit(uint8_t what) {
  state = EDIT;
  field = what;
  // a password is typed afresh; the others are there to be changed
  snprintf(typed, sizeof(typed), "%s", what == SS_ADDRESS ? url
           : what == SS_USERNAME ? user : "");
  message = "";
}

static void act(uint8_t action) {
  if(action == SS_OPEN) {
    state = VIEW;
    message = "";
  } else if(state == VIEW) {
    if(action == SS_ADDRESS || action == SS_USERNAME || action == SS_PASSWORD)
      edit(action);
    else if(action == SS_TEST) {
      const char *why = platform->test();
      message = why ? why : "THE SERVER ANSWERS";
    } else if(action == SS_BUILT_IN) {
      strcpy(url, built_in);
      user[0] = pass[0] = 0;
      message = "";
      keep();
    } else if(action == SS_CLOSE)
      state = OFF;
  } else if(state == EDIT) {
    if(action == LP_KEY_ERASE) erase();
    else if(action >= LP_KEY_CHARACTER && action < LP_KEY_CHARACTER + 95)
      ss_type((char)(32 + action - LP_KEY_CHARACTER));
    else if(action == SS_SAVE) save();
    else if(action == SS_CANCEL) {
      state = VIEW;
      memset(typed, 0, sizeof(typed));
      message = "";
    }
  }
}

bool ss_page(ls_line_t line, void *context, uint8_t action) {
  static char text[SS_URL + 16];
  if(!platform) return false;
  uint32_t now = platform->now_ms();
  // opened afresh from the settings: start from the beginning
  if(!action && now - shown_at > SHOWN_MS) state = OFF;
  if(state == OFF && action != SS_OPEN) return false;
  shown_at = now;
  if(action) act(action);
#define TEXT(...) do { snprintf(text, sizeof(text), __VA_ARGS__); \
    line(context, LP_LINE_TEXT, 0, text); } while(0)
#define CHOICE(a, s) line(context, LP_LINE_ACTION, (a), (s))
  if(state == VIEW) {
    TEXT("ADDRESS:");
    TEXT("%s", url);
    TEXT("USER NAME: %s", user[0] ? user : "NONE");
    TEXT("PASSWORD: %s", pass[0] ? "SET" : "NONE");
    if(message[0]) TEXT("%s", message);
    else if(pass[0] && !strncmp(url, "http://", 7))
      TEXT("HTTP: THE PASSWORD IS SENT UNPROTECTED");
    else TEXT(" ");
    CHOICE(SS_ADDRESS, "CHANGE THE ADDRESS");
    CHOICE(SS_USERNAME, "CHANGE THE USER NAME");
    CHOICE(SS_PASSWORD, "CHANGE THE PASSWORD");
    CHOICE(SS_TEST, "TEST THE SERVER");
    if(strcmp(url, built_in) || user[0] || pass[0])
      line(context, LP_LINE_HOLD, SS_BUILT_IN, "USE THE BUILT-IN SERVER (HOLD)");
    CHOICE(SS_CLOSE, "DONE");
    return true;
  }
  if(state == EDIT) {
    // a line ending in ':' before the one being typed names it (the menu's way)
    TEXT("%s", field == SS_ADDRESS ? "SERVER ADDRESS:"
         : field == SS_USERNAME ? "SERVER USER NAME:" : "SERVER PASSWORD:");
    // the end of a long one: it is typed on one line
    size_t n = strlen(typed);
    line(context, LP_LINE_ENTRY, SS_ENTRY, n > 30 ? typed + n - 30 : typed);
    TEXT("%s", message[0] ? message : " ");
    CHOICE(SS_SAVE, "SAVE");
    CHOICE(SS_CANCEL, "CANCEL");
    line(context, LP_LINE_LIVE, 0, "");
    return true;
  }
  return false;
#undef TEXT
#undef CHOICE
}

bool ss_typing(void) {
  return platform && state == EDIT && platform->now_ms() - shown_at <= SHOWN_MS;
}

void ss_enter(void) {
  if(state == EDIT) save();
}
