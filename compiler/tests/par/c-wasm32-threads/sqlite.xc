// SQLite built thread-safe (SQLITE_THREADSAFE=1), used by two xc threads at
// once: one shared connection (serialised by SQLite) and one of each
// thread's own (#1235).
#import "Stdio.xc"
#import "Thread.xc"
i32 sqlite3_open_v2(u8* name, pointer* db, i32 flags, u8* vfs);
i32 sqlite3_exec(pointer db, u8* sql, pointer cb, pointer arg, pointer* err);
i32 sqlite3_prepare_v2(pointer db, u8* sql, i32 n, pointer* stmt, pointer* tail);
i32 sqlite3_step(pointer stmt);
i64 sqlite3_column_int64(pointer stmt, i32 col);
i32 sqlite3_finalize(pointer stmt);
i32 sqlite3_close_v2(pointer db);
i32 sqlite3_threadsafe(void);

i64 scalar(pointer db, u8* sql)
    {
    pointer st = nil;
    sqlite3_prepare_v2(db, sql, (i32)-1, &st, nil);
    i64 v = (i64)-1;
    if (sqlite3_step(st) == (i32)100) v = sqlite3_column_int64(st, (i32)0);
    sqlite3_finalize(st);
    return v;
    }

class Writer : Object
    {
    pointer shared;
    i32 base;
    i64 own;
    void run(void)
        {
        pointer err = nil;
        for (i32 i = (i32)0; i < (i32)200; i = i + (i32)1)
            {
            String* q = String.withFormat("INSERT INTO t(v) VALUES (%d)", base + i);
            sqlite3_exec(shared, q.cString(), nil, nil, &err);
            }
        pointer mine = nil;
        sqlite3_open_v2((u8*)":memory:", &mine, (i32)6, (u8*)0);
        sqlite3_exec(mine, (u8*)"CREATE TABLE x(v); WITH RECURSIVE c(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM c WHERE n<1000) INSERT INTO x SELECT n FROM c;", nil, nil, &err);
        own = scalar(mine, (u8*)"SELECT sum(v) FROM x");
        sqlite3_close_v2(mine);
        }
    }

i32 main(void)
    {
    pointer db = nil;
    // SQLITE_OPEN_READWRITE | CREATE | FULLMUTEX: one connection, serialised by SQLite.
    sqlite3_open_v2((u8*)":memory:", &db, (i32)$10006, (u8*)0);
    pointer err = nil;
    sqlite3_exec(db, (u8*)"CREATE TABLE t(v INTEGER)", nil, nil, &err);
    Writer* a = new Writer();
    a.shared = db;
    a.base = (i32)0;
    Writer* b = new Writer();
    b.shared = db;
    b.base = (i32)1000;
    Thread* ta = Thread.spawn(&a.run);
    Thread* tb = Thread.spawn(&b.run);
    ta.join();
    tb.join();
    Stdio.printf("threadsafe %d rows %ld sum %ld own %ld %ld\n", sqlite3_threadsafe(),
                 scalar(db, (u8*)"SELECT count(*) FROM t"), scalar(db, (u8*)"SELECT sum(v) FROM t"), a.own, b.own);
    sqlite3_close_v2(db);
    return 0;
    }
