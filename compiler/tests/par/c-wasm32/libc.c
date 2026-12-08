// The C library without I/O: snprintf, qsort (a callback through the
// table), strtol, strcpy/strcat/strlen, and malloc/realloc/free over the
// one heap.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int cmp(const void *a, const void *b) { return *(const int *)a - *(const int *)b; }
int main(void) {
  char buf[64];
  int n = snprintf(buf, sizeof buf, "%d|%5.2f|%s|%x", 42, 3.14159, "ok", 255);
  int v[6] = {5, 3, 9, 1, 7, 2};
  qsort(v, 6, sizeof v[0], cmp);
  long t = strtol("-12345", 0, 10);
  char *p = malloc(10);
  strcpy(p, "abc");
  p = realloc(p, 1000);
  strcat(p, "defg");
  int len = (int)strlen(p);
  free(p);
  unsigned h = 0;
  for (int i = 0; buf[i]; i++) h = h * 31 + (unsigned char)buf[i];
  return (int)((h + n * 7 + v[0] + v[5] * 10 + (unsigned)t + len * 13) % 251);
}
