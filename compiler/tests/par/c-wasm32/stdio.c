// stdio: printf to standard output, fprintf to standard error, getenv,
// main(argc, argv) (libc asks the host for them), an atexit handler, and a
// last line with no newline, flushed by exit.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static void bye(void) { printf("atexit ran\n"); }
int main(int argc, char **argv) {
  atexit(bye);
  printf("hello %d %s %.3f\n", 42, "world", 2.5);
  fprintf(stderr, "to stderr %x\n", 0xbeef);
  const char *h = getenv("XCC_C_WASM32_TEST");
  printf("env %s\n", h ? h : "(none)");
  printf("argc>0 %d\n", argc > 0);
  for (int i = 0; i < 3; i++) printf("line %d\n", i);
  printf("no newline at the end");
  return 7;
}
