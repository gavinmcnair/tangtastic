/*
  http_tls_config.h - mbedTLS (the copy in deps/pico-sdk) as the HTTPS client
  uses it: a TLS 1.2 client and nothing else. The firmware and the Mac test
  (system/tests/https) compile the library with this same file.

  TLS 1.2 only: every Caddy and every proxy in common use offers it, and TLS 1.3
  would add the PSA crypto layer, more flash and more memory in the handshake.
  A server set to TLS 1.3 only is refused, with a message that says so.
*/
#ifndef HTTP_TLS_CONFIG_H
#define HTTP_TLS_CONFIG_H

#include <stddef.h>
#include <time.h>

/* ---- the platform (http_client.c) ---------------------------------------- */
// all of the library's memory is task memory (the FreeRTOS heap: the C
// library's is only a few KB), and some of that is never taken
#define MBEDTLS_PLATFORM_C
#define MBEDTLS_PLATFORM_MEMORY
#define MBEDTLS_PLATFORM_CALLOC_MACRO   http_tls_calloc
#define MBEDTLS_PLATFORM_FREE_MACRO     http_tls_free
void *http_tls_calloc(size_t count, size_t size);
void http_tls_free(void *block);

// certificate dates are checked against the time SNTP brought; 0 until then
#define MBEDTLS_HAVE_TIME
#define MBEDTLS_HAVE_TIME_DATE
#define MBEDTLS_PLATFORM_TIME_MACRO     http_tls_time
time_t http_tls_time(time_t *to);
#define MBEDTLS_PLATFORM_MS_TIME_ALT
#define MBEDTLS_PLATFORM_GMTIME_R_ALT

// random numbers: CTR_DRBG seeded from the chip's generators (pico_rand, in
// pico_mbedtls.c's mbedtls_hardware_poll)
#define MBEDTLS_ENTROPY_C
#define MBEDTLS_ENTROPY_HARDWARE_ALT
#define MBEDTLS_NO_PLATFORM_ENTROPY
#define MBEDTLS_CTR_DRBG_C

/* ---- TLS ------------------------------------------------------------------ */
#define MBEDTLS_SSL_TLS_C
#define MBEDTLS_SSL_CLI_C
#define MBEDTLS_SSL_PROTO_TLS1_2
#define MBEDTLS_SSL_SERVER_NAME_INDICATION
#define MBEDTLS_SSL_EXTENDED_MASTER_SECRET
// a later connection to the same server skips the certificate and key exchange
#define MBEDTLS_SSL_SESSION_TICKETS
#define MBEDTLS_KEY_EXCHANGE_ECDHE_ECDSA_ENABLED
#define MBEDTLS_KEY_EXCHANGE_ECDHE_RSA_ENABLED

// A server may send records of the full 16 KB (Caddy does, and takes no request
// for smaller ones). What is sent is one short request.
#define MBEDTLS_SSL_IN_CONTENT_LEN      16384
#define MBEDTLS_SSL_OUT_CONTENT_LEN     2048
// MBEDTLS_SSL_KEEP_PEER_CERTIFICATE is not set: the server's chain is dropped
// once checked

/* ---- certificates ---------------------------------------------------------- */
#define MBEDTLS_X509_USE_C
#define MBEDTLS_X509_CRT_PARSE_C
#define MBEDTLS_X509_RSASSA_PSS_SUPPORT
// the roots stay in flash: the library asks for the one it needs
#define MBEDTLS_X509_TRUSTED_CERTIFICATE_CALLBACK
// the owner's own root arrives as PEM text; BASE64 also makes the login header
#define MBEDTLS_PEM_PARSE_C
#define MBEDTLS_BASE64_C
#define MBEDTLS_ASN1_PARSE_C
#define MBEDTLS_ASN1_WRITE_C
#define MBEDTLS_OID_C
#define MBEDTLS_PK_C
#define MBEDTLS_PK_PARSE_C

/* ---- public keys ----------------------------------------------------------- */
#define MBEDTLS_BIGNUM_C
#define MBEDTLS_RSA_C
#define MBEDTLS_PKCS1_V15
#define MBEDTLS_PKCS1_V21
#define MBEDTLS_ECP_C
#define MBEDTLS_ECDH_C
#define MBEDTLS_ECDSA_C
#define MBEDTLS_ECP_DP_SECP256R1_ENABLED
#define MBEDTLS_ECP_DP_SECP384R1_ENABLED
#define MBEDTLS_ECP_NIST_OPTIM
// RSA up to 4096 bits (ISRG Root X1 and others)
#define MBEDTLS_MPI_MAX_SIZE            512
// only public RSA operations, with small exponents
#define MBEDTLS_MPI_WINDOW_SIZE         2
#define MBEDTLS_ECP_WINDOW_SIZE         4
#define MBEDTLS_ECP_FIXED_POINT_OPTIM   1
// the Cortex-M33's 32 x 32 -> 64 multiply and accumulate
#define MBEDTLS_HAVE_ASM

/* ---- hashes and ciphers ---------------------------------------------------- */
// SHA-256 in software: the SDK's hardware port (MBEDTLS_SHA256_ALT) has one unit
// and holds it from start to finish, and a handshake keeps several hashes open
// at once and copies them
#define MBEDTLS_SHA256_C
#define MBEDTLS_SHA384_C
#define MBEDTLS_SHA512_C
#define MBEDTLS_MD_C
#define MBEDTLS_CIPHER_C
// no AES hardware on this chip: ChaCha20-Poly1305 is asked for first
#define MBEDTLS_CHACHA20_C
#define MBEDTLS_POLY1305_C
#define MBEDTLS_CHACHAPOLY_C
#define MBEDTLS_AES_C
#define MBEDTLS_GCM_C
// the AES tables stay in flash (in RAM they would be 8 KB)
#define MBEDTLS_AES_ROM_TABLES
#define MBEDTLS_AES_FEWER_TABLES

#endif // HTTP_TLS_CONFIG_H
