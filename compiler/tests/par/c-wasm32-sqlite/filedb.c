#include <stdio.h>
#include "sqlite3.h"
static int row(void *u, int n, char **v, char **c) { for (int i = 0; i < n; i++) printf("%s=%s ", c[i], v[i] ? v[i] : "NULL"); printf("\n"); return 0; }
static int run(const char *vfs) {
  sqlite3 *db; char *err = 0;
  remove("test.db");
  if (sqlite3_open_v2("test.db", &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, vfs) != SQLITE_OK) { printf("open failed: %s\n", sqlite3_errmsg(db)); return 1; }
  if (sqlite3_exec(db, "CREATE TABLE t(id INTEGER PRIMARY KEY, name TEXT);"
                       "INSERT INTO t(name) VALUES ('ada'),('bob'),('cy');", 0, 0, &err) != SQLITE_OK) { printf("write error: %s\n", err); return 2; }
  sqlite3_close(db);
  if (sqlite3_open_v2("test.db", &db, SQLITE_OPEN_READONLY, vfs) != SQLITE_OK) { printf("reopen failed\n"); return 3; }
  if (sqlite3_exec(db, "SELECT count(*) AS n, group_concat(name) AS names FROM t;", row, 0, &err) != SQLITE_OK) { printf("read error: %s\n", err); return 4; }
  sqlite3_close(db);
  FILE *f = fopen("test.db", "rb"); fseek(f, 0, SEEK_END); long sz = ftell(f); fclose(f);
  printf("file size %ld\n", sz);
  remove("test.db");
  return 0;
}
int main(void) { int r = run(0); if (r) { printf("default vfs failed (%d), unix-none:\n", r); r = run("unix-none"); } return r; }
