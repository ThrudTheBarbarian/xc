#include <stdio.h>
#include "sqlite3.h"
static int row(void *u, int n, char **v, char **c) { for (int i = 0; i < n; i++) printf("%s=%s ", c[i], v[i] ? v[i] : "NULL"); printf("\n"); return 0; }
int main(void) {
  sqlite3 *db; char *err = 0;
  if (sqlite3_open(":memory:", &db) != SQLITE_OK) { printf("open failed\n"); return 1; }
  const char *sql =
    "CREATE TABLE t(id INTEGER PRIMARY KEY, name TEXT, score REAL);"
    "BEGIN;"
    "INSERT INTO t(name, score) VALUES ('ada', 9.5), ('bob', 7.25), ('cy', 8.0);"
    "COMMIT;"
    "SELECT count(*) AS n, sum(score) AS total FROM t;"
    "SELECT name FROM t WHERE score > 7.5 ORDER BY name;"
    "SELECT upper(name) || '-' || length(name) AS x FROM t ORDER BY id DESC LIMIT 2;";
  if (sqlite3_exec(db, sql, row, 0, &err) != SQLITE_OK) { printf("error: %s\n", err); return 2; }
  printf("version %s\n", sqlite3_libversion());
  sqlite3_close(db);
  return 0;
}
