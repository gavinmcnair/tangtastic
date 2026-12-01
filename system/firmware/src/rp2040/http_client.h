/*
  http_client.h

  Minimal HTTP/1.0 GET client used to stream files (cores, games, music, lists)
  from a web server, over plain TCP or TLS. The body is streamed as it arrives
  rather than buffered whole: core files are several MB, far more than this
  MCU's free RAM.

  "https://host[:port]/path": the server's certificate chain, its dates and the
  host name are checked, always. There is no falling back to an unchecked or a
  plain connection. Trusted are the roots in http_roots.h and the owner's own
  (http_set_extra_ca). It needs the time: until SNTP has brought it
  (http_clock_set), every https request fails.

  "http://host[:port]/path": as before, unprotected.

  Redirects are not followed. Each request has a connection of its own.
*/
#ifndef HTTP_CLIENT_H
#define HTTP_CLIENT_H

#include <stdint.h>
#include <stdbool.h>

typedef struct {
  int sock;
  void *tls;               // the TLS connection, NULL for plain http
  uint32_t left;           // bytes of the body not yet handed out
  uint8_t leftover[1024];  // the header, then the body bytes that came with it
  int leftover_len;
  int leftover_pos;
  char modified[40];       // the Last-Modified header, or empty
  bool gzip;               // the body is gzip (Content-Encoding)
} http_get_ctx_t;

// Parses "http[s]://host[:port]/path", connects, sends the GET request,
// and parses the response status/Content-Length header. On success,
// ctx is ready for http_get_read() calls and *size_out holds the
// body length from the Content-Length header. On failure nothing is
// left open and http_last_error() says why.
bool http_get_open(const char *url, http_get_ctx_t *ctx, uint32_t *size_out);

// A GET that also takes the file compressed ("Accept-Encoding: gzip"). ctx->gzip
// says what came: when true, the body and *size_out are those of the gzip stream
// (unpack.h unpacks it). The other two calls never ask for that, and fail should
// a server send any encoding regardless
bool http_get_gzip_open(const char *url, http_get_ctx_t *ctx, uint32_t *size_out);

// The same, asking only what a GET would answer (a HEAD request): the size and
// ctx->modified are set and no body follows. Close it as usual
bool http_head_open(const char *url, http_get_ctx_t *ctx, uint32_t *size_out);

// Reads up to maxlen bytes of body data into buf. Returns the number
// of bytes read (0 to maxlen), or -1 on error. A return of 0 before
// the expected size is reached means the connection closed early.
// Never more than the size is handed out; after it, 0
int http_get_read(http_get_ctx_t *ctx, uint8_t *buf, int maxlen);

void http_get_close(http_get_ctx_t *ctx);

// The login (HTTP Basic) for one server. "origin" is a URL of that server: its
// scheme, host and port count, nothing after them. The login is sent only with
// requests whose scheme, host and port are those. NULL or empty (the origin, or
// both the user and the password) clears it; so does one that cannot be used (a
// bad origin, a ':' in the user name, more than 255 bytes together). It is
// never printed or logged. On http:// it travels unprotected.
void http_set_login(const char *origin, const char *user, const char *password);

// The owner's own root certificate or certificates (up to four CA certificates
// as PEM text, such as the root of a Caddy "tls internal"), trusted besides the
// built-in ones; the text is not needed afterwards. NULL or empty clears.
// False: the text was not usable, and no extra root is trusted now
bool http_set_extra_ca(const char *pem);

// Why the latest request failed (or http_set_extra_ca): a short upper case
// sentence of at most 44 characters for the screen, or "" if it did not. One
// for all tasks: read it straight after the call that failed
const char *http_last_error(void);

// The time, in seconds since 1970 UTC, as SNTP brought it. lwipopts.h calls
// this from SNTP_SET_SYSTEM_TIME
void http_clock_set(uint32_t unix_seconds);
// For an https address while the time is unknown: asks that server for it (a
// moment's blocking). True once the time is known
bool http_clock_fetch(const char *url);

#endif // HTTP_CLIENT_H
