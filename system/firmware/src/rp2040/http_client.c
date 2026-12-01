/*
  http_client.c

  See http_client.h. TLS is mbedTLS as set up in http_tls_config.h; the Mac test
  (system/tests/https) compiles this file as it is, over a thin shim.

  Memory: all of it is task memory (the FreeRTOS heap). A TLS connection costs
  about 20 KB while open, most of it the 16 KB a server's record may need, and
  more while it is being made. Connections are made one at a time, so that this
  peak is paid once, and an allocation that would leave less than HTTP_TLS_SPARE
  for everyone else is refused: the request then fails, saying so.
*/

#define MBEDTLS_ALLOW_PRIVATE_ACCESS

#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <strings.h>
#include <ctype.h>

#include "FreeRTOS.h"
#include "task.h"
#include "semphr.h"
#include "pico/time.h"

#include "lwip/sockets.h"
#include "lwip/inet.h"
#include "lwip/netdb.h"
#include "lwip/tcpip.h"
#include "lwip/apps/sntp.h"

#include "mbedtls/platform.h"
#include "mbedtls/platform_util.h"
#include "mbedtls/platform_time.h"
#include "mbedtls/ssl.h"
#include "mbedtls/ssl_ciphersuites.h"
#include "mbedtls/net_sockets.h"        // only its error numbers
#include "mbedtls/x509_crt.h"
#include "mbedtls/entropy.h"
#include "mbedtls/ctr_drbg.h"
#include "mbedtls/base64.h"

#include "http_client.h"
#include "http_roots.h"
#include "../debug.h"

#define HTTP_HOST_MAX      254          // a name's most, and the end
#define HTTP_REQUEST_MAX   2048         // the whole request
#define HTTP_HEADERS_MAX   16384        // a reply's header lines together
#define HTTP_TIMEOUT_S     10           // a connection silent this long is dead
#define HTTP_HANDSHAKE_MS  30000        // making a TLS connection, all of it
#define HTTP_CLOCK_WAIT_MS 8000         // the first wait for the time
#define HTTP_CLOCK_FLOOR   1750000000u  // June 2025: anything earlier is not the time
#define HTTP_TLS_SPARE     (12u * 1024u) // task memory TLS never takes
#define HTTP_SESSIONS      2            // servers whose TLS session is kept
#define HTTP_SESSION_S     3600u        // how long after a full check
#define HTTP_EXTRA_CAS     4
#define HTTP_LOGIN_MAX     255          // "user:password"
#ifndef HTTP_DATE_PORT
#define HTTP_DATE_PORT     80           // where the server is asked the date; 0: never
#endif

// asked only when neither the network (DHCP) nor config.ini names a time server;
// "" never asks anyone else
#ifndef HTTP_NTP_FALLBACK
#define HTTP_NTP_FALLBACK  "pool.ntp.org"
#endif

/* ---- why it failed -------------------------------------------------------- */
// at most 44 characters each: they go on the screen
#define E_URL        "THE ADDRESS IS NOT VALID"
#define E_URL_LONG   "THE ADDRESS IS TOO LONG"
#define E_MEMORY     "NOT ENOUGH MEMORY"
#define E_SOCKET     "NO NETWORK CONNECTION IS FREE"
#define E_FIND       "CANNOT FIND THE SERVER"
#define E_CONNECT    "THE SERVER DOES NOT ANSWER"
#define E_SILENT     "THE SERVER STOPPED ANSWERING"
#define E_CUT        "THE CONNECTION WAS CUT SHORT"
#define E_CLOCK      "THE CLOCK IS NOT SET YET"
#define E_UNTRUSTED  "THE CERTIFICATE IS NOT TRUSTED"
#define E_NAME       "THE CERTIFICATE IS FOR ANOTHER NAME"
#define E_EXPIRED    "THE CERTIFICATE HAS EXPIRED"
#define E_FUTURE     "THE CERTIFICATE IS NOT VALID YET"
#define E_WEAK       "THE CERTIFICATE IS NOT ACCEPTABLE"
#define E_REFUSED    "THE SERVER REFUSED THE SECURE CONNECTION"
#define E_VERSION    "THE SERVER'S TLS VERSION IS NOT SUPPORTED"
#define E_NOT_TLS    "THE SERVER DOES NOT SPEAK HTTPS"
#define E_TLS        "THE SECURE CONNECTION FAILED"
#define E_BUSY       "ANOTHER SECURE CONNECTION IS STUCK"
#define E_REPLY      "THE SERVER'S ANSWER WAS NOT UNDERSTOOD"
#define E_SIZE       "THE SERVER DID NOT SAY THE FILE'S SIZE"
#define E_PASSWORD   "THE SERVER REFUSED THE PASSWORD"
#define E_ASKS       "THE SERVER ASKS FOR A PASSWORD"
#define E_FORBIDDEN  "THE SERVER REFUSED THE REQUEST"
#define E_NOT_FOUND  "THE FILE IS NOT ON THE SERVER"
#define E_USE_HTTPS  "THIS SERVER NEEDS AN HTTPS:// ADDRESS"
#define E_MOVED      "THE SERVER SENT US TO ANOTHER ADDRESS"
#define E_CA         "THE OWN ROOT CERTIFICATE IS NOT USABLE"

static const char *volatile last_error = "";

const char *http_last_error(void) { return last_error; }

static bool fail(const char *why) {
  last_error = why;
  usb_debugf("http: %s", why);
  return false;
}

/* ---- locks ---------------------------------------------------------------- */
// state_lock: the login, the extra roots, the kept sessions, the random numbers.
// connect_lock: one TLS connection being made at a time
static SemaphoreHandle_t state_lock, connect_lock;

static bool make_lock(SemaphoreHandle_t *lock) {
  if(*lock) return true;
  SemaphoreHandle_t made = xSemaphoreCreateMutex();
  taskENTER_CRITICAL();
  if(!*lock) { *lock = made; made = NULL; }
  taskEXIT_CRITICAL();
  if(made) vSemaphoreDelete(made);
  return *lock != NULL;
}

static bool locks(void) { return make_lock(&state_lock) && make_lock(&connect_lock); }
static void state_take(void) { xSemaphoreTake(state_lock, portMAX_DELAY); }
static void state_give(void) { xSemaphoreGive(state_lock); }

/* ---- the time ------------------------------------------------------------- */
static uint32_t clock_seconds;          // 0: not known
static uint64_t clock_at_us;            // when it was that
static bool clock_waited;

void http_clock_set(uint32_t unix_seconds) {
  if(unix_seconds < HTTP_CLOCK_FLOOR) return;
  uint64_t now = time_us_64();
  taskENTER_CRITICAL();
  clock_seconds = unix_seconds;
  clock_at_us = now;
  taskEXIT_CRITICAL();
}

static uint32_t clock_now(void) {
  taskENTER_CRITICAL();
  uint32_t seconds = clock_seconds;
  uint64_t at = clock_at_us;
  taskEXIT_CRITICAL();
  return seconds ? seconds + (uint32_t)((time_us_64() - at) / 1000000u) : 0;
}

// Most home routers name no time server, and none is built into this software's
// SNTP: then, and only then, a public one is asked. Runs in lwIP's thread
static void clock_ask_elsewhere(void *unused) {
  (void)unused;
#if SNTP_SERVER_DNS
  if(!HTTP_NTP_FALLBACK[0] || !sntp_enabled()) return;
  for(int i = 0; i < SNTP_MAX_SERVERS; i++)
    if(!ip_addr_isany(sntp_getserver(i)) || sntp_getservername(i)) return;
  sntp_stop();
  sntp_setservername(0, HTTP_NTP_FALLBACK);
  sntp_init();
#endif
}

// waits for the time the first time round; later calls only look
static bool clock_ready(void) {
  if(clock_now()) return true;
  tcpip_callback(clock_ask_elsewhere, NULL);
  uint32_t limit = clock_waited ? 0 : HTTP_CLOCK_WAIT_MS;
  for(uint32_t waited = 0; waited < limit && !clock_now(); waited += 100)
    vTaskDelay(pdMS_TO_TICKS(100));
  clock_waited = true;
  return clock_now() != 0;
}

/* ---- what mbedTLS asks of the platform (http_tls_config.h) ---------------- */
static volatile unsigned memory_refused;

void *http_tls_calloc(size_t count, size_t size) {
  if(size && count > SIZE_MAX / size) return NULL;
  size_t bytes = count * size;
  if(!bytes) bytes = 1;
  void *block = NULL;
  if(xPortGetFreeHeapSize() >= bytes + HTTP_TLS_SPARE) block = pvPortMalloc(bytes);
  if(!block) {
    memory_refused++;
    return NULL;
  }
  memset(block, 0, bytes);
  return block;
}

void http_tls_free(void *block) { if(block) vPortFree(block); }

time_t http_tls_time(time_t *to) {
  time_t now = (time_t)clock_now();
  if(to) *to = now;
  return now;
}

mbedtls_ms_time_t mbedtls_ms_time(void) { return (mbedtls_ms_time_t)(time_us_64() / 1000u); }

struct tm *mbedtls_platform_gmtime_r(const mbedtls_time_t *when, struct tm *to) {
  return gmtime_r(when, to);
}

/* ---- the address ---------------------------------------------------------- */
typedef struct {
  bool https;
  uint16_t port;
  char host[HTTP_HOST_MAX];
  const char *path;             // inside the URL given, or "/"
} url_t;

static bool url_parse(const char *url, url_t *u) {
  const char *p;
  if(!url) return false;
  if(!strncasecmp(url, "http://", 7)) { u->https = false; u->port = 80; p = url + 7; }
  else if(!strncasecmp(url, "https://", 8)) { u->https = true; u->port = 443; p = url + 8; }
  else return false;
  size_t n = 0;
  for(; p[n] && p[n] != ':' && p[n] != '/'; n++)
    if(!isalnum((unsigned char)p[n]) && p[n] != '-' && p[n] != '.' && p[n] != '_') return false;
  if(!n || n >= sizeof(u->host)) return false;
  memcpy(u->host, p, n);
  u->host[n] = '\0';
  p += n;
  if(*p == ':') {
    uint32_t port = 0;
    int digits = 0;
    for(p++; *p >= '0' && *p <= '9' && digits < 6; p++, digits++)
      port = port * 10 + (uint32_t)(*p - '0');
    if(!digits || !port || port > 65535) return false;
    u->port = (uint16_t)port;
  }
  if(*p && *p != '/') return false;
  u->path = *p ? p : "/";
  // nothing that could start a line of its own in the request
  for(const char *q = u->path; *q; q++)
    if((unsigned char)*q < 0x20 || *q == 0x7f) return false;
  return true;
}

/* ---- the login ------------------------------------------------------------ */
typedef struct {
  bool https;
  uint16_t port;
  char host[HTTP_HOST_MAX];
  char line[24 + 4 * ((HTTP_LOGIN_MAX + 2) / 3) + 3];  // the whole header line
} login_t;

static login_t *login;

void http_set_login(const char *origin, const char *user, const char *password) {
  if(!locks()) return;          // then there has never been one
  if(!user) user = "";
  if(!password) password = "";
  login_t *next = NULL;
  size_t u = strlen(user), p = strlen(password);
  if(origin && *origin && (u || p) && u + 1 + p <= HTTP_LOGIN_MAX && !strchr(user, ':')) {
    url_t at;
    next = pvPortMalloc(sizeof(login_t));
    if(next && url_parse(origin, &at)) {
      char plain[HTTP_LOGIN_MAX + 1];
      memcpy(plain, user, u);
      plain[u] = ':';
      memcpy(plain + u + 1, password, p);
      next->https = at.https;
      next->port = at.port;
      strcpy(next->host, at.host);
      strcpy(next->line, "Authorization: Basic ");
      size_t used = strlen(next->line), wrote = 0;
      mbedtls_base64_encode((unsigned char *)next->line + used, sizeof(next->line) - used - 2,
                            &wrote, (const unsigned char *)plain, u + 1 + p);
      strcpy(next->line + used + wrote, "\r\n");
      mbedtls_platform_zeroize(plain, sizeof(plain));
    } else if(next) {
      vPortFree(next);
      next = NULL;
    }
  }
  state_take();
  login_t *old = login;
  login = next;
  state_give();
  if(old) {
    mbedtls_platform_zeroize(old, sizeof(*old));
    vPortFree(old);
  }
}

// the request as text, to be freed after sending; NULL after fail(). *with_login
// says whether the password went into it
static char *request_make(const char *method, const url_t *u, bool gzip, bool *with_login) {
  char port[8] = "";
  if(u->port != (u->https ? 443 : 80)) snprintf(port, sizeof(port), ":%u", (unsigned)u->port);
  state_take();
  const char *auth = "";
  if(login && login->https == u->https && login->port == u->port &&
     !strcasecmp(login->host, u->host))
    auth = login->line;
  *with_login = *auth != '\0';
  size_t room = strlen(u->path) + strlen(u->host) + strlen(auth) + 160;
  char *text = NULL;
  if(room <= HTTP_REQUEST_MAX && (text = pvPortMalloc(room)) != NULL)
    snprintf(text, room, "%s %s HTTP/1.0\r\nHost: %s%s\r\nUser-Agent: TangLoader/1.0\r\n"
             "%s%sConnection: close\r\n\r\n", method, u->path, u->host, port,
             gzip ? "Accept-Encoding: gzip\r\n" : "", auth);
  state_give();
  if(!text) fail(room > HTTP_REQUEST_MAX ? E_URL_LONG : E_MEMORY);
  return text;
}

/* ---- trusted roots -------------------------------------------------------- */
static struct {
  uint8_t *der;
  uint16_t length, subject, subject_length;
} extra[HTTP_EXTRA_CAS];
static int extras;
static unsigned trust_changes;

static int add_candidate(mbedtls_x509_crt **list, const uint8_t *der, size_t length, bool copy) {
  if(!*list) {
    *list = mbedtls_calloc(1, sizeof(mbedtls_x509_crt));
    if(!*list) return MBEDTLS_ERR_X509_ALLOC_FAILED;
    mbedtls_x509_crt_init(*list);
  }
  return copy ? mbedtls_x509_crt_parse_der(*list, der, length)
              : mbedtls_x509_crt_parse_der_nocopy(*list, der, length);
}

static bool issued_by(const mbedtls_x509_crt *child, const uint8_t *name, size_t length) {
  return child->issuer_raw.len == length && !memcmp(child->issuer_raw.p, name, length);
}

// mbedTLS asks for the roots that could have signed "child": only those are
// unpacked, so the rest cost no memory. The list is the library's to free
static int find_roots(void *unused, const mbedtls_x509_crt *child, mbedtls_x509_crt **candidates) {
  (void)unused;
  mbedtls_x509_crt *list = NULL;
  int r = 0;
  state_take();
  for(int i = 0; !r && i < extras; i++)
    if(issued_by(child, extra[i].der + extra[i].subject, extra[i].subject_length))
      r = add_candidate(&list, extra[i].der, extra[i].length, true);
  state_give();
  for(size_t i = 0; !r && i < sizeof(http_roots) / sizeof(http_roots[0]); i++) {
    const http_root_t *root = &http_roots[i];
    if(issued_by(child, root->der + root->subject, root->subject_length))
      r = add_candidate(&list, root->der, root->length, false);
  }
  if(r) {
    if(list) {
      mbedtls_x509_crt_free(list);
      mbedtls_free(list);
    }
    return MBEDTLS_ERR_X509_ALLOC_FAILED;
  }
  *candidates = list;
  return 0;
}

/* ---- kept sessions -------------------------------------------------------- */
// A server's session, so that the next connection to it (each request has its
// own) needs no certificate check and no public key work. For an hour after the
// full check, and forgotten when the trusted roots change
typedef struct {
  uint16_t port;
  char host[HTTP_HOST_MAX];
  uint32_t checked;             // when the certificate was; 0: nothing kept
  mbedtls_ssl_session session;
} kept_t;

typedef struct {
  mbedtls_ssl_config config;
  mbedtls_entropy_context entropy;
  mbedtls_ctr_drbg_context random;
  kept_t kept[HTTP_SESSIONS];
} shared_t;

static shared_t *shared;        // made at the first https request, then kept

static void kept_forget(kept_t *k) {            // with state_lock
  if(!k->checked) return;
  mbedtls_ssl_session_free(&k->session);
  k->checked = 0;
}

static kept_t *kept_find(const url_t *u) {      // with state_lock
  for(int i = 0; i < HTTP_SESSIONS; i++) {
    kept_t *k = &shared->kept[i];
    if(k->checked && k->port == u->port && !strcasecmp(k->host, u->host)) return k;
  }
  return NULL;
}

bool http_set_extra_ca(const char *pem) {
  last_error = "";
  if(!locks()) return fail(E_MEMORY);
  uint8_t *der[HTTP_EXTRA_CAS] = {0};
  uint16_t length[HTTP_EXTRA_CAS], subject[HTTP_EXTRA_CAS], subject_length[HTTP_EXTRA_CAS];
  int count = 0;
  const char *why = NULL;
  if(pem && *pem) {
    unsigned refused = memory_refused;
    mbedtls_x509_crt chain;
    mbedtls_x509_crt_init(&chain);
    if(mbedtls_x509_crt_parse(&chain, (const unsigned char *)pem, strlen(pem) + 1) != 0)
      why = E_CA;
    for(mbedtls_x509_crt *c = &chain; !why && c && c->raw.len; c = c->next) {
      if(count == HTTP_EXTRA_CAS || c->raw.len > 4096 ||
         mbedtls_x509_crt_get_ca_istrue(c) != 1) { why = E_CA; break; }
      der[count] = pvPortMalloc(c->raw.len);
      if(!der[count]) { why = E_MEMORY; break; }
      memcpy(der[count], c->raw.p, c->raw.len);
      length[count] = (uint16_t)c->raw.len;
      subject[count] = (uint16_t)(c->subject_raw.p - c->raw.p);
      subject_length[count] = (uint16_t)c->subject_raw.len;
      count++;
    }
    mbedtls_x509_crt_free(&chain);
    if(!why && !count) why = E_CA;
    if(why && memory_refused != refused) why = E_MEMORY;
  }
  if(why) {
    while(count) vPortFree(der[--count]);
  }
  state_take();
  while(extras) vPortFree(extra[--extras].der);
  for(; extras < count; extras++) {
    extra[extras].der = der[extras];
    extra[extras].length = length[extras];
    extra[extras].subject = subject[extras];
    extra[extras].subject_length = subject_length[extras];
  }
  trust_changes++;
  if(shared)
    for(int i = 0; i < HTTP_SESSIONS; i++) kept_forget(&shared->kept[i]);
  state_give();
  return why ? fail(why) : true;
}

/* ---- the socket ----------------------------------------------------------- */
// lwip_recv(), and *silent set when it failed because nothing came in time.
// Told by the clock: errno here need not be the one lwIP sets
static int socket_receive(int sock, void *to, size_t length, bool *silent) {
  uint64_t began = time_us_64();
  int n = (int)lwip_recv(sock, to, length, 0);
  if(n < 0 && time_us_64() - began >= (HTTP_TIMEOUT_S * 1000u - 500u) * 1000ull) *silent = true;
  return n;
}

/* ---- TLS ------------------------------------------------------------------ */
typedef struct {
  mbedtls_ssl_context ssl;
  int sock;
  uint64_t deadline_us;         // while the connection is being made, else 0
  bool checked;                 // a certificate was examined: not a resumption
  bool silent;                  // gave up waiting
  bool broken;                  // no goodbye is worth sending
} tls_t;

// ChaCha20 first: it is the quick one without AES hardware, and a server that
// sees it at the head of the list takes it
static const int suites[] = {
  MBEDTLS_TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256,
  MBEDTLS_TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256,
  MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256,
  MBEDTLS_TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256,
  MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384,
  MBEDTLS_TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384,
  0
};

static const uint16_t groups[] = {
  MBEDTLS_SSL_IANA_TLS_GROUP_SECP256R1,
  MBEDTLS_SSL_IANA_TLS_GROUP_SECP384R1,
  MBEDTLS_SSL_IANA_TLS_GROUP_NONE
};

static int tls_random(void *unused, unsigned char *to, size_t length) {
  (void)unused;
  state_take();
  int r = mbedtls_ctr_drbg_random(&shared->random, to, length);
  state_give();
  return r;
}

static void shared_free(shared_t *s) {
  mbedtls_ssl_config_free(&s->config);
  mbedtls_ctr_drbg_free(&s->random);
  mbedtls_entropy_free(&s->entropy);
  http_tls_free(s);
}

// with connect_lock
static bool shared_ready(void) {
  if(shared) return true;
  shared_t *s = http_tls_calloc(1, sizeof(shared_t));
  if(!s) return false;
  mbedtls_ssl_config_init(&s->config);
  mbedtls_entropy_init(&s->entropy);
  mbedtls_ctr_drbg_init(&s->random);
  if(mbedtls_ctr_drbg_seed(&s->random, mbedtls_entropy_func, &s->entropy,
                           (const unsigned char *)"http", 4) != 0 ||
     mbedtls_ssl_config_defaults(&s->config, MBEDTLS_SSL_IS_CLIENT, MBEDTLS_SSL_TRANSPORT_STREAM,
                                 MBEDTLS_SSL_PRESET_DEFAULT) != 0) {
    shared_free(s);
    return false;
  }
  mbedtls_ssl_conf_authmode(&s->config, MBEDTLS_SSL_VERIFY_REQUIRED);
  mbedtls_ssl_conf_ca_cb(&s->config, find_roots, NULL);
  mbedtls_ssl_conf_rng(&s->config, tls_random, NULL);
  mbedtls_ssl_conf_ciphersuites(&s->config, suites);
  mbedtls_ssl_conf_groups(&s->config, groups);
  state_take();
  shared = s;
  state_give();
  return true;
}

static int bio_receive(void *context, unsigned char *to, size_t length) {
  tls_t *t = context;
  if(t->deadline_us && time_us_64() > t->deadline_us) {
    t->silent = true;
    return MBEDTLS_ERR_SSL_TIMEOUT;
  }
  int n = socket_receive(t->sock, to, length, &t->silent);
  if(n >= 0) return n;
  return t->silent ? MBEDTLS_ERR_SSL_TIMEOUT : MBEDTLS_ERR_NET_RECV_FAILED;
}

static int bio_send(void *context, const unsigned char *from, size_t length) {
  tls_t *t = context;
  int n = (int)lwip_send(t->sock, from, length, 0);
  return n > 0 ? n : MBEDTLS_ERR_NET_SEND_FAILED;
}

static int certificate_seen(void *context, mbedtls_x509_crt *crt, int depth, uint32_t *flags) {
  (void)crt; (void)depth; (void)flags;          // judges nothing
  ((tls_t *)context)->checked = true;
  return 0;
}

static const char *handshake_why(tls_t *t, int r) {
  if(r == MBEDTLS_ERR_X509_CERT_VERIFY_FAILED) {
    uint32_t flags = mbedtls_ssl_get_verify_result(&t->ssl);
    if(flags == 0xffffffffu) return E_UNTRUSTED;
    if(flags & MBEDTLS_X509_BADCERT_NOT_TRUSTED) return E_UNTRUSTED;
    if(flags & MBEDTLS_X509_BADCERT_CN_MISMATCH) return E_NAME;
    if(flags & MBEDTLS_X509_BADCERT_EXPIRED) return E_EXPIRED;
    if(flags & MBEDTLS_X509_BADCERT_FUTURE) return E_FUTURE;
    return E_WEAK;
  }
  if(t->silent) return E_SILENT;
  switch(r) {
    case MBEDTLS_ERR_SSL_FATAL_ALERT_MESSAGE:
      return t->ssl.in_msg && t->ssl.in_msg[1] == MBEDTLS_SSL_ALERT_MSG_PROTOCOL_VERSION
             ? E_VERSION : E_REFUSED;
    case MBEDTLS_ERR_SSL_BAD_PROTOCOL_VERSION: return E_VERSION;
    case MBEDTLS_ERR_SSL_INVALID_RECORD: return E_NOT_TLS;
    case MBEDTLS_ERR_SSL_CONN_EOF:
    case MBEDTLS_ERR_NET_RECV_FAILED:
    case MBEDTLS_ERR_NET_SEND_FAILED: return E_CUT;
    default: return E_TLS;
  }
}

static void tls_end(tls_t *t) {
  mbedtls_ssl_free(&t->ssl);
  http_tls_free(t);
}

// with connect_lock
static bool tls_connect(http_get_ctx_t *ctx, const url_t *u) {
  unsigned refused = memory_refused;
  if(!shared_ready()) return fail(E_MEMORY);
  tls_t *t = http_tls_calloc(1, sizeof(tls_t));
  if(!t) return fail(E_MEMORY);
  mbedtls_ssl_init(&t->ssl);
  t->sock = ctx->sock;
  t->deadline_us = time_us_64() + HTTP_HANDSHAKE_MS * 1000ull;
  int r = mbedtls_ssl_setup(&t->ssl, &shared->config);
  if(!r) r = mbedtls_ssl_set_hostname(&t->ssl, u->host);     // SNI, and the name checked
  if(r) {
    tls_end(t);
    return fail(memory_refused != refused || r == MBEDTLS_ERR_SSL_ALLOC_FAILED ? E_MEMORY : E_TLS);
  }
  mbedtls_ssl_set_verify(&t->ssl, certificate_seen, t);
  mbedtls_ssl_set_bio(&t->ssl, t, bio_send, bio_receive, NULL);

  uint32_t offered = 0;         // when the offered session's certificate was checked
  state_take();
  unsigned trusted_as = trust_changes;
  kept_t *k = kept_find(u);
  if(k) {
    uint32_t now = clock_now();
    if(now < k->checked || now - k->checked >= HTTP_SESSION_S) kept_forget(k);
    else if(mbedtls_ssl_set_session(&t->ssl, &k->session) == 0) offered = k->checked;
  }
  state_give();

  do r = mbedtls_ssl_handshake(&t->ssl);
  while(r == MBEDTLS_ERR_SSL_WANT_READ || r == MBEDTLS_ERR_SSL_WANT_WRITE);
  // checked here too: nothing goes to a server that did not pass
  if(!r && mbedtls_ssl_get_verify_result(&t->ssl) != 0) r = MBEDTLS_ERR_X509_CERT_VERIFY_FAILED;
  if(r) {
    const char *why = memory_refused != refused || r == MBEDTLS_ERR_SSL_ALLOC_FAILED
                      ? E_MEMORY : handshake_why(t, r);
    usb_debugf("http: TLS handshake -0x%04x", (unsigned)-r);
    state_take();
    if(offered && (k = kept_find(u)) != NULL) kept_forget(k);
    state_give();
    tls_end(t);
    return fail(why);
  }
  t->deadline_us = 0;
  usb_debugf("http: secure, %s%s", mbedtls_ssl_get_ciphersuite(&t->ssl),
             t->checked ? "" : ", session resumed");

  state_take();
  if(trusted_as == trust_changes) {
    k = kept_find(u);
    if(!k) {            // an empty place, else the oldest
      k = &shared->kept[0];
      for(int i = 1; i < HTTP_SESSIONS; i++)
        if(shared->kept[i].checked < k->checked) k = &shared->kept[i];
    }
    kept_forget(k);
    mbedtls_ssl_session_init(&k->session);
    uint32_t checked = t->checked || !offered ? clock_now() : offered;
    if(mbedtls_ssl_get_session(&t->ssl, &k->session) == 0) {
      k->port = u->port;
      strcpy(k->host, u->host);
      k->checked = checked;
    } else
      mbedtls_ssl_session_free(&k->session);
  }
  state_give();
  ctx->tls = t;
  return true;
}

static bool tls_start(http_get_ctx_t *ctx, const url_t *u) {
  if(xSemaphoreTake(connect_lock, pdMS_TO_TICKS(HTTP_HANDSHAKE_MS + 15000)) != pdTRUE)
    return fail(E_BUSY);
  bool ok = tls_connect(ctx, u);
  xSemaphoreGive(connect_lock);
  return ok;
}

/* ---- bytes in and out, either way ----------------------------------------- */
// how many came; 0: the other end has closed; -1: failed, *why says how
static int io_read(http_get_ctx_t *ctx, void *to, int length, const char **why) {
  tls_t *t = ctx->tls;
  if(!t) {
    bool silent = false;
    int n = socket_receive(ctx->sock, to, (size_t)length, &silent);
    if(n > 0) return n;
    *why = silent ? E_SILENT : E_CUT;
    return n < 0 ? -1 : 0;
  }
  int r;
  do r = mbedtls_ssl_read(&t->ssl, to, (size_t)length);
  while(r == MBEDTLS_ERR_SSL_WANT_READ || r == MBEDTLS_ERR_SSL_WANT_WRITE);
  if(r > 0) return r;
  *why = t->silent ? E_SILENT : E_CUT;
  t->broken = true;
  if(r == 0 || r == MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY || r == MBEDTLS_ERR_SSL_CONN_EOF) return 0;
  usb_debugf("http: TLS read -0x%04x", (unsigned)-r);
  if(r == MBEDTLS_ERR_SSL_ALLOC_FAILED) *why = E_MEMORY;
  else if(!t->silent && r != MBEDTLS_ERR_NET_RECV_FAILED) *why = E_TLS;
  return -1;
}

static bool io_send(http_get_ctx_t *ctx, const char *from, size_t length) {
  tls_t *t = ctx->tls;
  while(length) {
    int n;
    if(!t) n = (int)lwip_send(ctx->sock, from, length, 0);
    else {
      do n = mbedtls_ssl_write(&t->ssl, (const unsigned char *)from, length);
      while(n == MBEDTLS_ERR_SSL_WANT_READ || n == MBEDTLS_ERR_SSL_WANT_WRITE);
      if(n <= 0) t->broken = true;
    }
    if(n <= 0) return false;
    from += n;
    length -= (size_t)n;
  }
  return true;
}

/* ---- the reply's header --------------------------------------------------- */
typedef struct {
  int status;
  bool have_length, bad, encoded, gzip, to_https;
  uint32_t length;
  uint32_t date;                // of the Date header, seconds since 1970; or 0
} reply_t;

// the value if "line" is the header "name", whatever the capitals, else NULL
static const char *http_header(const char *line, const char *name) {
  size_t n = strlen(name);
  if(strncasecmp(line, name, n) || line[n] != ':') return NULL;
  const char *value = line + n + 1;
  while(*value == ' ' || *value == '\t') value++;
  return value;
}

// the value is exactly this word
static bool http_is(const char *value, const char *word) {
  size_t n = strlen(word);
  if(strncasecmp(value, word, n)) return false;
  value += n;
  while(*value == ' ' || *value == '\t') value++;
  return !*value;
}

static int digits_at(const char *p, int count) {
  int n = 0;
  for(int i = 0; i < count; i++) {
    if(p[i] < '0' || p[i] > '9') return -1;
    n = n * 10 + (p[i] - '0');
  }
  return n;
}

// "Tue, 01 Dec 2026 15:15:58 GMT" as seconds since 1970; 0: not such a date
static uint32_t http_date(const char *v) {
  static const char months[] = "JanFebMarAprMayJunJulAugSepOctNovDec";
  const char *p = strchr(v, ',');
  if(!p || strlen(p) < 26 || strncmp(p + 22, " GMT", 4)) return 0;
  int day = digits_at(p + 2, 2), year = digits_at(p + 9, 4);
  int hour = digits_at(p + 14, 2), minute = digits_at(p + 17, 2);
  int second = digits_at(p + 20, 2), month = 0;
  for(int i = 0; i < 12; i++)
    if(!strncmp(p + 5, months + 3 * i, 3)) month = i + 1;
  if(!month || day < 1 || day > 31 || year < 2025 || year > 2105 || hour < 0 ||
     hour > 23 || minute < 0 || minute > 59 || second < 0 || second > 60) return 0;
  // days since 1970, counting years from March
  uint32_t y = (uint32_t)(year - (month <= 2)), era = y / 400, yoe = y - era * 400;
  uint32_t doy = (153u * (uint32_t)(month > 2 ? month - 3 : month + 9) + 2) / 5 +
                 (uint32_t)day - 1;
  uint32_t days = era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468;
  return days * 86400u + (uint32_t)(hour * 3600 + minute * 60 + second);
}

static void header_line(http_get_ctx_t *ctx, reply_t *reply, const char *line) {
  const char *v;
  if((v = http_header(line, "Content-Length")) != NULL) {
    uint64_t n = 0;
    const char *p = v;
    while(*p >= '0' && *p <= '9' && n <= UINT32_MAX) n = n * 10 + (uint64_t)(*p++ - '0');
    bool good = p != v;
    while(*p == ' ' || *p == '\t') p++;
    if(!good || *p || n > UINT32_MAX || (reply->have_length && reply->length != (uint32_t)n))
      reply->bad = true;
    reply->length = (uint32_t)n;
    reply->have_length = true;
  } else if((v = http_header(line, "Content-Encoding")) != NULL) {
    if(!http_is(v, "identity")) {
      reply->encoded = true;
      reply->gzip = http_is(v, "gzip") || http_is(v, "x-gzip");
    }
  } else if((v = http_header(line, "Transfer-Encoding")) != NULL) {
    if(!http_is(v, "identity")) reply->bad = true;      // not for HTTP/1.0
  } else if((v = http_header(line, "Last-Modified")) != NULL) {
    snprintf(ctx->modified, sizeof(ctx->modified), "%.*s", (int)sizeof(ctx->modified) - 1, v);
  } else if((v = http_header(line, "Date")) != NULL) {
    reply->date = http_date(v);
  } else if((v = http_header(line, "Location")) != NULL) {
    reply->to_https = !strncasecmp(v, "https://", 8);
  }
}

// Reads the header a chunk at a time into ctx->leftover, taking whole lines out
// of it as they are complete: proxies add long headers of their own, and a line
// too long for the buffer (none of ours is) is passed over. Whatever of the body
// arrived with the last of them stays for http_get_read()
static bool read_header(http_get_ctx_t *ctx, reply_t *reply) {
  char *buffer = (char *)ctx->leftover;
  int fill = 0;
  uint32_t total = 0;
  bool first = true, passing = false;
  memset(reply, 0, sizeof(*reply));
  for(;;) {
    char *end = memchr(buffer, '\n', (size_t)fill);
    if(!end) {
      if(fill == (int)sizeof(ctx->leftover)) {
        if(first) return fail(E_REPLY);
        passing = true;
        fill = 0;
      }
      const char *why = E_CUT;
      int n = io_read(ctx, buffer + fill, (int)sizeof(ctx->leftover) - fill, &why);
      if(n <= 0) return fail(why);
      fill += n;
      total += (uint32_t)n;
      if(total > HTTP_HEADERS_MAX + sizeof(ctx->leftover)) return fail(E_REPLY);
      continue;
    }
    int used = (int)(end - buffer) + 1;
    *end = '\0';
    if(end > buffer && end[-1] == '\r') end[-1] = '\0';
    bool done = false;
    if(passing) passing = false;
    else if(first) {
      // "HTTP/1.x NNN ..."
      const char *p = strncmp(buffer, "HTTP/", 5) ? NULL : strchr(buffer, ' ');
      if(!p || !isdigit((unsigned char)p[1]) || !isdigit((unsigned char)p[2]) ||
         !isdigit((unsigned char)p[3]) || (p[4] && p[4] != ' ')) return fail(E_REPLY);
      reply->status = (p[1] - '0') * 100 + (p[2] - '0') * 10 + (p[3] - '0');
      first = false;
    } else if(!buffer[0]) done = true;
    else header_line(ctx, reply, buffer);
    fill -= used;
    memmove(buffer, buffer + used, (size_t)fill);
    if(done) break;
  }
  ctx->leftover_len = fill;
  ctx->leftover_pos = 0;
  return true;
}

static bool status_fail(const reply_t *reply, bool with_login) {
  static char other[44];
  usb_debugf("http: status %d", reply->status);
  switch(reply->status) {
    case 401: return fail(with_login ? E_PASSWORD : E_ASKS);
    case 403: return fail(E_FORBIDDEN);
    case 404: return fail(E_NOT_FOUND);
    case 301: case 302: case 303: case 307: case 308:
      return fail(reply->to_https ? E_USE_HTTPS : E_MOVED);
    default:
      snprintf(other, sizeof(other), "THE SERVER ANSWERED WITH ERROR %d", reply->status);
      return fail(other);
  }
}

/* ---- the three requests --------------------------------------------------- */
static bool http_connect(http_get_ctx_t *ctx, const url_t *u) {
  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_port = PP_HTONS(u->port);
  addr.sin_addr.s_addr = inet_addr(u->host);
  if(addr.sin_addr.s_addr == IPADDR_NONE) {
    // not a dotted address: look the name up (DNS, or multicast DNS for
    // names ending in .local)
    struct addrinfo hints, *res = NULL;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    if(lwip_getaddrinfo(u->host, NULL, &hints, &res) != 0 || !res) return fail(E_FIND);
    addr.sin_addr = ((struct sockaddr_in*)res->ai_addr)->sin_addr;
    lwip_freeaddrinfo(res);
  }

  int sock = lwip_socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if(sock < 0) return fail(E_SOCKET);

  // Without this, a connection that dies mid-transfer (AP drops,
  // server goes away) leaves lwip_recv() blocking forever with no
  // way out - identified as one of the two reasons tonight's "large
  // core kills WiFi" bug didn't just recover on its own (see
  // design notes). Generous timeout: this is still a
  // genuinely slow transfer for a multi-MB file, not a fast request.
  struct timeval timeout = { .tv_sec = HTTP_TIMEOUT_S, .tv_usec = 0 };
  lwip_setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
  lwip_setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));

  if(lwip_connect(sock, (struct sockaddr*)&addr, sizeof(addr)) < 0) {
    lwip_close(sock);
    return fail(E_CONNECT);
  }
  ctx->sock = sock;
  return true;
}

// While no time server has answered: the date every web server puts on its
// replies, asked of the server in use on its plain port. Nothing secret goes
// there (the login is for the https address only). Like SNTP it is not signed,
// so someone on the way could give a wrong time; one before HTTP_CLOCK_FLOOR
// is not believed (http_clock_set)
static void clock_from_server(const url_t *u) {
  if(!HTTP_DATE_PORT) return;
  http_get_ctx_t *ctx = pvPortMalloc(sizeof(*ctx));
  if(!ctx) return;
  memset(ctx, 0, sizeof(*ctx));
  ctx->sock = -1;
  url_t plain = *u;
  plain.https = false;
  plain.port = HTTP_DATE_PORT;
  char request[HTTP_HOST_MAX + 48];
  int n = snprintf(request, sizeof(request), "HEAD / HTTP/1.0\r\nHost: %s\r\n\r\n",
                   u->host);
  reply_t reply;
  if(http_connect(ctx, &plain) && io_send(ctx, request, (size_t)n) &&
     read_header(ctx, &reply)) http_clock_set(reply.date);
  http_get_close(ctx);
  vPortFree(ctx);
  last_error = "";
}

bool http_clock_fetch(const char *address) {
  url_t u;
  if(!url_parse(address, &u)) return clock_now() != 0;
  if(u.https && !clock_now()) clock_from_server(&u);
  return clock_now() != 0;
}

// everything after the address is understood: on false the caller closes
static bool http_ask(const char *method, const url_t *u, bool gzip, http_get_ctx_t *ctx,
                     uint32_t *size_out) {
  if(u->https) {
    if(!clock_now()) clock_from_server(u);
    if(!clock_ready()) return fail(E_CLOCK);
  }
  if(!http_connect(ctx, u)) return false;
  if(u->https && !tls_start(ctx, u)) return false;

  // made after the connection is, and so after the server has proved itself
  bool with_login = false;
  char *request = request_make(method, u, gzip, &with_login);
  if(!request) return false;
  size_t length = strlen(request);
  bool sent = io_send(ctx, request, length);
  mbedtls_platform_zeroize(request, length);
  vPortFree(request);
  if(!sent) return fail(E_CUT);

  reply_t reply;
  if(!read_header(ctx, &reply)) return false;
  if(reply.status != 200) return status_fail(&reply, with_login);
  if(reply.bad) return fail(E_REPLY);
  if(!reply.have_length) return fail(E_SIZE);
  if(reply.encoded) {
    if(!gzip || !reply.gzip) return fail(E_REPLY);      // not asked for
    ctx->gzip = true;
  }
  *size_out = reply.length;
  if(!strcmp(method, "HEAD")) ctx->leftover_len = 0;
  else ctx->left = reply.length;
  return true;
}

static bool http_open(const char *method, const char *url, bool gzip,
                      http_get_ctx_t *ctx, uint32_t *size_out) {
  memset(ctx, 0, sizeof(*ctx));
  ctx->sock = -1;
  last_error = "";

  url_t u;
  if(!url_parse(url, &u)) return fail(E_URL);
  if(!locks()) return fail(E_MEMORY);
  if(!http_ask(method, &u, gzip, ctx, size_out)) {
    usb_debugf("http: %s %s failed", method, url);      // a URL never holds the login
    http_get_close(ctx);
    return false;
  }
  return true;
}

bool http_get_open(const char *url, http_get_ctx_t *ctx, uint32_t *size_out) {
  return http_open("GET", url, false, ctx, size_out);
}

bool http_get_gzip_open(const char *url, http_get_ctx_t *ctx, uint32_t *size_out) {
  return http_open("GET", url, true, ctx, size_out);
}

bool http_head_open(const char *url, http_get_ctx_t *ctx, uint32_t *size_out) {
  return http_open("HEAD", url, false, ctx, size_out);
}

int http_get_read(http_get_ctx_t *ctx, uint8_t *buf, int maxlen) {
  if(ctx->sock < 0) return -1;
  if(!ctx->left || maxlen <= 0) return 0;
  if((uint32_t)maxlen > ctx->left) maxlen = (int)ctx->left;
  int n;
  if(ctx->leftover_pos < ctx->leftover_len) {
    n = ctx->leftover_len - ctx->leftover_pos;
    if(n > maxlen) n = maxlen;
    memcpy(buf, ctx->leftover + ctx->leftover_pos, (size_t)n);
    ctx->leftover_pos += n;
  } else {
    const char *why = E_CUT;
    n = io_read(ctx, buf, maxlen, &why);
    if(n <= 0) {
      fail(why);
      return n;
    }
  }
  ctx->left -= (uint32_t)n;
  return n;
}

void http_get_close(http_get_ctx_t *ctx) {
  tls_t *t = ctx->tls;
  if(t) {
    if(!t->broken) mbedtls_ssl_close_notify(&t->ssl);
    tls_end(t);
    ctx->tls = NULL;
  }
  if(ctx->sock >= 0) {
    lwip_close(ctx->sock);
    ctx->sock = -1;
  }
  ctx->left = 0;
}
