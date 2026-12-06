//xtc-flags: --par-style=cpu
//xtc-na: xt6502, m68k, arm9, wasm32 — FileHandle is on the hosted targets (wasm32: #1042)
// FileHandle (#1041): reads and writes at offsets with no shared cursor, a
// gap written past the end reading as zeros, length and truncate, sync, a
// read-only reopen, an exclusive create refused on a file that exists, an
// atomic move that replaces its target, and more handles open at once than
// the old eight.
#import "Stdio.xc"
#import "FileHandle.xc"
#import "Directory.xc"

i32 main(void)
{
    String* a = String.withCString("fh_test_a.dat");
    String* b = String.withCString("fh_test_b.dat");
    FileHandle* f = FileHandle.open(a, (u32)(FILE_READ | FILE_WRITE | FILE_CREATE | FILE_TRUNCATE));
    if (f == (FileHandle*)0)
        {
        Stdio.printf("open failed\n");
        return 1;
        }
    i64 w1 = f.writeAt((u64)0, (u8*)"hello", (u32)5);
    i64 w2 = f.writeAt((u64)10, (u8*)"world", (u32)5);
    Stdio.printf("wrote %lld %lld, length %lld\n", w1, w2, f.length());
    u8 buf[16];
    i64 got = f.readAt((u64)0, &buf[0], (u32)16);
    u32 zeros = (u32)0;
    for (u32 i = (u32)5; i < (u32)10; i = i + (u32)1)
        if (buf[i] == (u8)0)
            zeros = zeros + (u32)1;
    Stdio.printf("read %lld: %c%c%c%c%c, %u zeros, %c%c%c%c%c\n", got, buf[0], buf[1], buf[2], buf[3], buf[4],
                 zeros, buf[10], buf[11], buf[12], buf[13], buf[14]);
    // Two reads at different offsets, in either order: no shared cursor.
    i64 r1 = f.readAt((u64)10, &buf[0], (u32)2);
    i64 r2 = f.readAt((u64)1, &buf[2], (u32)2);
    Stdio.printf("cursorless: %lld %lld %c%c%c%c\n", r1, r2, buf[0], buf[1], buf[2], buf[3]);
    Stdio.printf("past the end: %lld\n", f.readAt((u64)100, &buf[0], (u32)4));
    Stdio.printf("truncate %d, length %lld\n", f.truncate((u64)7) ? 1 : 0, f.length());
    Stdio.printf("sync %d\n", f.sync() ? 1 : 0);
    f.close();
    f.close();
    Stdio.printf("closed: %d, read after close %lld\n", f.isOpen() ? 1 : 0, f.readAt((u64)0, &buf[0], (u32)1));

    FileHandle* r = FileHandle.open(a, (u32)FILE_READ);
    Data* d = r.readDataAt((u64)0, (u32)64);
    Stdio.printf("reopened: %u bytes, write refused %d\n", d.length(), r.writeAt((u64)0, (u8*)"x", (u32)1) < (i64)0 ? 1 : 0);
    r.close();

    FileHandle* ex = FileHandle.open(a, (u32)(FILE_WRITE | FILE_CREATE | FILE_EXCLUSIVE));
    Stdio.printf("exclusive on an existing file: %d, error %u (exists)\n", ex == (FileHandle*)0 ? 0 : 1, FileHandle.openError());
    FileHandle* none = FileHandle.open(String.withCString("fh_test_none/x.dat"), (u32)FILE_READ);
    Stdio.printf("a missing file: %d, error %u (not found)\n", none == (FileHandle*)0 ? 0 : 1, FileHandle.openError());

    // b holds other bytes; moving a over it replaces it.
    FileHandle* g = FileHandle.open(b, (u32)(FILE_WRITE | FILE_CREATE | FILE_TRUNCATE));
    g.writeDataAt((u64)0, Data.withBytes((u8*)"OLDOLDOLDOLD", (u32)12));
    g.sync();
    g.close();
    bool moved = Directory.move(a, b);
    bool synced = Directory.sync(String.withCString("."));
    FileHandle* h = FileHandle.open(b, (u32)FILE_READ);
    Stdio.printf("moved %d, synced %d, b is %lld bytes\n", moved ? 1 : 0, synced ? 1 : 0, h.length());
    h.close();

    // A hundred handles on one file at once.
    Array* hs = new Array();
    u32 opened = (u32)0;
    for (u32 i = (u32)0; i < (u32)100; i = i + (u32)1)
        {
        FileHandle* x = FileHandle.open(b, (u32)FILE_READ);
        if (x != (FileHandle*)0)
            {
            hs.add((Object*)x);
            opened = opened + (u32)1;
            }
        }
    u32 readOk = (u32)0;
    for (u32 i = (u32)0; i < hs.count(); i = i + (u32)1)
        {
        FileHandle* x = (FileHandle*)hs.get(i);
        if (x.readAt((u64)i % (u64)7, &buf[0], (u32)1) == (i64)1)
            readOk = readOk + (u32)1;
        x.close();
        }
    Stdio.printf("%u handles open at once, %u read\n", opened, readOk);
    Directory.remove(b);
    Stdio.printf("removed: %d\n", FileHandle.open(b, (u32)FILE_READ) == (FileHandle*)0 ? 1 : 0);
    return 0;
}
