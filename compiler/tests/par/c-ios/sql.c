/* c-ios/sql.c: a C program on iOS using the system SQLite (#1098): an
   in-memory database, a table, rows in a transaction, a sum and a text
   query. */
#include <stdio.h>
#include <string.h>
#include <sqlite3.h>

static int row(void *acc, int n, char **vals, char **names)
{
    (void)n; (void)names;
    strncat((char *)acc, vals[0] ? vals[0] : "null", 63 - strlen((char *)acc));
    strncat((char *)acc, ";", 63 - strlen((char *)acc));
    return 0;
}

int main(void)
{
    sqlite3 *db;
    if (sqlite3_open(":memory:", &db) != SQLITE_OK) { printf("open failed\n"); return 1; }
    char *err = NULL;
    sqlite3_exec(db, "create table t (k integer primary key, v integer, s text)", NULL, NULL, &err);
    sqlite3_exec(db, "begin", NULL, NULL, &err);
    sqlite3_stmt *st;
    sqlite3_prepare_v2(db, "insert into t (v, s) values (?, ?)", -1, &st, NULL);
    for (int i = 1; i <= 100; i++) {
        char s[16];
        snprintf(s, sizeof s, "r%d", i);
        sqlite3_bind_int(st, 1, i * i);
        sqlite3_bind_text(st, 2, s, -1, SQLITE_TRANSIENT);
        sqlite3_step(st);
        sqlite3_reset(st);
    }
    sqlite3_finalize(st);
    sqlite3_exec(db, "commit", NULL, NULL, &err);
    sqlite3_prepare_v2(db, "select count(*), sum(v) from t", -1, &st, NULL);
    sqlite3_step(st);
    printf("rows %d, sum %lld\n", sqlite3_column_int(st, 0), (long long)sqlite3_column_int64(st, 1));
    sqlite3_finalize(st);
    char acc[64] = "";
    sqlite3_exec(db, "select s from t where v % 1000 = 0 order by k", row, acc, &err);
    printf("%s\n", acc);
    sqlite3_close(db);
    return 0;
}
