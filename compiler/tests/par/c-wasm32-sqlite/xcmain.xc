#import "Stdio.xc"
pointer sqlite3_libversion(void);
i32 sqlite3_open_v2(u8* name, pointer* db, i32 flags, u8* vfs);
i32 sqlite3_exec(pointer db, u8* sql, pointer cb, pointer arg, pointer* err);
i32 sqlite3_prepare_v2(pointer db, u8* sql, i32 n, pointer* stmt, pointer* tail);
i32 sqlite3_step(pointer stmt);
pointer sqlite3_column_text(pointer stmt, i32 col);
i64 sqlite3_column_int64(pointer stmt, i32 col);
i32 sqlite3_finalize(pointer stmt);
i32 sqlite3_close_v2(pointer db);

i32 main(void)
    {
    pointer db = nil;
    if (sqlite3_open_v2((u8*)":memory:", &db, (i32)6, (u8*)0) != (i32)0)
        {
        Stdio.printf("open failed\n");
        return 1;
        }
    pointer err = nil;
    sqlite3_exec(db, (u8*)"CREATE VIRTUAL TABLE m USING fts5(body); INSERT INTO m VALUES ('alpha river'), ('beta'), ('river delta');", nil, nil, &err);
    pointer st = nil;
    sqlite3_prepare_v2(db, (u8*)"SELECT body, rowid FROM m WHERE m MATCH 'river' ORDER BY rowid", (i32)-1, &st, nil);
    while (sqlite3_step(st) == (i32)100)
        Stdio.printf("%s %ld\n", (u8*)sqlite3_column_text(st, (i32)0), sqlite3_column_int64(st, (i32)1));
    sqlite3_finalize(st);
    sqlite3_close_v2(db);
    Stdio.printf("version %s\n", (u8*)sqlite3_libversion());
    return 0;
    }
