// Native check of cpc_autotype.h. Writes the key events for a tagged launch
// name as a Verilog task, which the system simulation replays on the core.
//   test_autotype OUT.vh
#include <stdio.h>
#include "cpc_autotype.h"

static int fails;
static FILE *out;
static int down_count[512];

static void check(int ok, const char *what) {
  if(ok) printf("ok:   %s\n", what);
  else { printf("FAIL: %s\n", what); fails++; }
}

static void key(uint8_t usage, uint8_t modifier, bool down) {
  fprintf(out, "        key_event(8'h%02x, 8'd%d, 1'b%d);\n", usage, modifier, down);
  down_count[(modifier ? 256 : 0) + usage] += down ? 1 : -1;
}
static void wait_ms(int ms) { (void)ms; }

static int gives(const char *name, const char *want) {
  char text[24];
  bool got = cpc_command_from_name(name, text, sizeof(text));
  if(!want) return !got;
  return got && !strcmp(text, want);
}

int main(int argc, char **argv) {
  if(argc != 2) return 2;
  check(gives("library/Amstrad%20CPC_Laser%20Squad%20%5Brun%3Ddisc%5D.dsk", "run\"disc\n"),
        "URL encoded name with [run=disc]");
  check(gives("Laser Squad [RUN=DISC].dsk", "run\"disc\n"), "plain name, capitals");
  check(gives("x%20%5Bcpm%5D.dsk", "|cpm\n"), "[cpm]");
  check(gives("x [run=game.bin].dsk", "run\"game.bin\n"), "name with an extension");
  check(gives("library/Amstrad%20CPC_Laser%20Squad%20%28Europe%29.dsk", "run\"disc\n"),
        "no tag on a disk: run\"disc");
  check(gives("Data [noauto].dsk", NULL) && gives("x [noauto][run=disc].dsk", NULL),
        "[noauto] types nothing");
  check(gives("", NULL) && gives(".dsk", NULL) && gives("x.cdt.bak", NULL), "no file: nothing");
  check(gives("Game (1989).cdt", "|tape\nrun\"\n\n") && gives("x%20.TZX", "|tape\nrun\"\n\n"),
        "a tape: |tape, run\", Return");
  check(gives("Game [464].cdt", "run\"\n\n"), "a tape on the 464: no |tape");
  check(gives("x [run=].dsk", NULL) && gives("x [run=muchtoolonganame].dsk", NULL) &&
        gives("x [run=disc.dsk", NULL), "broken tags are ignored");
  check(gives("x%2", NULL) && gives("%", NULL), "truncated escapes are harmless");

  check(cpc_model_from_name("Old%20Game%20%5B464%5D%5Brun%3Ddisc%5D.dsk") == 2 &&
        cpc_model_from_name("x [664].dsk") == 1 && cpc_model_from_name("x [6128].dsk") == 0 &&
        cpc_model_from_name("Laser Squad (1989) 464.dsk") == -1, "model tags");
  check(gives("Old%20Game%20%5B464%5D%5Brun%3Ddisc%5D.dsk", "run\"disc\n"),
        "a model tag and a command together");

  uint8_t u; bool s; int unmapped = 0;
  for(const char *c = "abcdefghijklmnopqrstuvwxyz0123456789!#$&'()_-.|\"\n"; *c; c++)
    if(!cpc_key_for(*c, &u, &s)) unmapped++;
  check(!unmapped, "every character an AMSDOS command needs has a key");

  out = fopen(argv[1], "w");
  if(!out) return 2;
  char text[24];
  cpc_command_from_name("Amstrad%20CPC_Laser%20Squad%20%5Brun%3Ddisc%5D.dsk", text, sizeof(text));
  fprintf(out, "task autotype_keys;\n    begin\n");
  cpc_type(text, key, wait_ms);
  fprintf(out, "    end\nendtask\n");
  fclose(out);
  int stuck = 0;
  for(int i = 0; i < 512; i++) stuck += down_count[i] != 0;
  check(!stuck, "every key pressed is released");

  printf(fails ? "%d AUTOTYPE CHECKS FAILED\n" : "ALL AUTOTYPE CHECKS PASSED\n", fails);
  return fails != 0;
}
