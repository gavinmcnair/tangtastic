// cpc_autotype.h -- from cpc/integration/, in the firmware since 2026-11-26,
// with run"disc made the default for a .dsk.
//
// After a launch, types the command that starts a CPC disk, and picks the
// machine. Both are chosen on the Mac and written into the file name:
//     Laser Squad [run=disc].dsk     types  run"disc  and Return
//     Some Game [cpm].dsk            types  |cpm      and Return
//     Old Game [464][run=disc].dsk   runs it on the CPC 464
//     Any other.dsk                   types  run"disc  and Return
//     Data Disk [noauto].dsk          types nothing
//     Some Tape.cdt / .tzx            types  |tape, run"  and two Returns
//                                     ([464] in the name: run" and two Returns)
// Without a model tag the model of cpc.ini is kept.
//
// Plain C with no dependencies, so cpc/sim/run.sh can test it on the Mac and
// replay the key events on the core.
#ifndef CPC_AUTOTYPE_H
#define CPC_AUTOTYPE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

// "modifier" and "usage" as kbd_tx_hid_ps2_make() takes them (ps2helper.c):
// for a modifier, usage is the bit number (1 = left shift).
typedef void (*cpc_key_t)(uint8_t usage, uint8_t modifier, bool down);
typedef void (*cpc_wait_t)(int ms);

static inline int cpc_hex_digit(char c) {
  if(c >= '0' && c <= '9') return c - '0';
  if(c >= 'a' && c <= 'f') return c - 'a' + 10;
  if(c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

// a file name in lower case with %XX undone (names in pending files are as the
// web server's address has them)
static inline void cpc_plain_name(const char *name, char *plain, size_t cap) {
  size_t n = 0;
  for(const char *p = name; *p && n < cap - 1; p++) {
    char c = *p;
    if(c == '%' && cpc_hex_digit(p[1]) >= 0 && cpc_hex_digit(p[2]) >= 0) {
      c = (char)(cpc_hex_digit(p[1]) * 16 + cpc_hex_digit(p[2]));
      p += 2;
    }
    if(c >= 'A' && c <= 'Z') c += 'a' - 'A';
    plain[n++] = c;
  }
  plain[n] = 0;
}

// The core's "Model" setting (id Y) a name asks for: 0 = 6128, 1 = 664,
// 2 = 464; -1 if it does not say.
static inline int cpc_model_from_name(const char *name) {
  static char plain[300];            // too big for a small task stack
  cpc_plain_name(name, plain, sizeof(plain));
  if(strstr(plain, "[464]")) return 2;
  if(strstr(plain, "[664]")) return 1;
  if(strstr(plain, "[6128]")) return 0;
  return -1;
}

// The command for a file name. Returns false if there is nothing to type.
// out gets e.g. "run\"disc\n".
static inline bool cpc_command_from_name(const char *name, char *out, size_t cap) {
  static char plain[300];
  cpc_plain_name(name, plain, sizeof(plain));
  if(strstr(plain, "[noauto]")) return false;

  const char *tag = strstr(plain, "[run=");
  if(tag) {
    tag += 5;
    const char *end = strchr(tag, ']');
    size_t len = end ? (size_t)(end - tag) : 0;
    // an AMSDOS name: up to 8, a dot and up to 3 characters
    if(!len || len > 12 || cap < len + 6) return false;
    memcpy(out, "run\"", 4);
    memcpy(out + 4, tag, len);
    out[4 + len] = '\n';
    out[5 + len] = 0;
    return true;
  }
  if(strstr(plain, "[cpm]") && cap >= 6) {
    strcpy(out, "|cpm\n");
    return true;
  }
  // a tape (slot 2): select the tape drive (|tape, AMSDOS machines only), then
  // run" and one more Return for "Press PLAY then any key": the keyboard buffer
  // holds it until BASIC asks. The 464 has no AMSDOS without a disk: no |tape.
  size_t tl = strlen(plain);
  if(tl > 4 && (!strcmp(plain + tl - 4, ".cdt") || !strcmp(plain + tl - 4, ".tzx")) && cap >= 16) {
    strcpy(out, strstr(plain, "[464]") ? "run\"\n\n" : "|tape\nrun\"\n\n");
    return true;
  }
  // most disks start this way (a tape or the BASIC prompt gets nothing)
  size_t length = strlen(plain);
  if(length > 4 && !strcmp(plain + length - 4, ".dsk") && cap >= 10) {
    strcpy(out, "run\"disc\n");
    return true;
  }
  return false;
}

// US keyboard position of a character on the CPC's keys (the core maps by
// position, hid_cpc_matrix.v). Returns false for a character not covered.
static inline bool cpc_key_for(char c, uint8_t *usage, bool *shift) {
  *shift = false;
  if(c >= 'a' && c <= 'z') { *usage = (uint8_t)(0x04 + c - 'a'); return true; }
  if(c >= '1' && c <= '9') { *usage = (uint8_t)(0x1e + c - '1'); return true; }
  switch(c) {
    case '0':  *usage = 0x27; return true;
    case '\n': *usage = 0x28; return true;
    case ' ':  *usage = 0x2c; return true;
    case '-':  *usage = 0x2d; return true;
    case '.':  *usage = 0x37; return true;
    case ',':  *usage = 0x36; return true;
  }
  *shift = true;
  // Shift + 1..9 give ! " # $ % & ' ( ) on the CPC, Shift + 0 gives _
  static const char over_digits[] = "!\"#$%&'()";
  const char *d = c ? strchr(over_digits, c) : NULL;
  if(d) { *usage = (uint8_t)(0x1e + (d - over_digits)); return true; }
  switch(c) {
    case '_': *usage = 0x27; return true;
    case '=': *usage = 0x2d; return true;
    case '|': *usage = 0x2f; return true;   // the CPC's @ key
  }
  return false;
}

// Each key is held and released for long enough for the CPC, which looks at
// its keyboard 50 times a second.
static inline void cpc_type(const char *text, cpc_key_t key, cpc_wait_t wait) {
  for(; *text; text++) {
    uint8_t usage;
    bool shift;
    if(!cpc_key_for(*text, &usage, &shift)) continue;
    if(shift) { key(1, 1, true); wait(40); }
    key(usage, 0, true);
    wait(60);
    key(usage, 0, false);
    if(shift) { wait(20); key(1, 1, false); }
    wait(60);
  }
}

#endif
