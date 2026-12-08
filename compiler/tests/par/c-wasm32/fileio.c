// Files: fopen to write, append, read and update, fgets, fseek/ftell,
// rename, remove, and a missing file (ENOENT), in the program's working
// directory (node: the file layer's root; a page: OPFS).
#include <stdio.h>
#include <string.h>
#include <errno.h>
int main(void) {
  FILE *f = fopen("notes.txt", "w");
  if (!f) { printf("open w failed %d\n", errno); return 1; }
  for (int i = 0; i < 5; i++) fprintf(f, "line %d of five\n", i);
  fclose(f);
  f = fopen("notes.txt", "a"); fputs("appended\n", f); fclose(f);
  f = fopen("notes.txt", "r");
  char buf[64]; int n = 0;
  while (fgets(buf, sizeof buf, f)) { n++; if (n == 3 || n == 6) printf("read: %s", buf); }
  fseek(f, 0, SEEK_END); long size = ftell(f);
  fseek(f, 5, SEEK_SET); int c = fgetc(f);
  fclose(f);
  printf("lines %d size %ld char5 %c\n", n, size, c);
  printf("rename %d\n", rename("notes.txt", "moved.txt"));
  printf("old gone %d\n", fopen("notes.txt", "r") == NULL);
  f = fopen("moved.txt", "r+"); fseek(f, 0, SEEK_SET); fputs("LINE", f); fclose(f);
  f = fopen("moved.txt", "r"); fgets(buf, sizeof buf, f); fclose(f); printf("first: %s", buf);
  printf("remove %d\n", remove("moved.txt"));
  printf("missing errno ENOENT %d\n", fopen("nope.txt", "r") == NULL && errno == ENOENT);
  return 0;
}
