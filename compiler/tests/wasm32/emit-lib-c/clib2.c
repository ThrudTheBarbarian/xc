#include <stdio.h>
#include <stdlib.h>
int c_report(int x) {
  char *p = malloc(32);
  snprintf(p, 32, "v=%d", x);
  printf("lib says %s\n", p);
  free(p);
  return x + 1;
}
