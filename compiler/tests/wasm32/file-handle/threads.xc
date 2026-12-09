// Files from a program's threads (#1170): main writes one, a thread reads it
// and writes another, which main reads back after the join; and a file main
// holds open is read by the thread through main's handle.
#import "Stdio.xc"
#import "Thread.xc"
#import "FileHandle.xc"

class Copier : Object
    {
    FileHandle* shared;
    i64 got;
    i64 viaShared;
    void run(void)
        {
        u8 buf[16];
        FileHandle* a = FileHandle.open(String.withCString("th_a.txt"), (u32)FILE_READ);
        if (a == (FileHandle*)0)
            return;
        got = a.readAt((u64)0, &buf[0], (u32)16);
        a.close();
        FileHandle* b = FileHandle.open(String.withCString("th_b.txt"), (u32)(FILE_WRITE | FILE_CREATE | FILE_TRUNCATE));
        if (b != (FileHandle*)0)
            {
            b.writeAt((u64)0, &buf[0], (u32)got);
            b.writeAt((u64)got, (u8*)"!", (u32)1);
            b.close();
            }
        viaShared = shared.readAt((u64)0, &buf[0], (u32)4);
        }
    }

i32 main(void)
    {
    FileHandle* a = FileHandle.open(String.withCString("th_a.txt"), (u32)(FILE_READ | FILE_WRITE | FILE_CREATE | FILE_TRUNCATE));
    if (a == (FileHandle*)0)
        {
        Stdio.printf("open failed\n");
        return 1;
        }
    a.writeAt((u64)0, (u8*)"from main", (u32)9);
    a.sync();
    Copier* c = new Copier();
    c.shared = a;
    Thread* t = Thread.spawn(&c.run);
    t.join();
    u8 buf[16];
    FileHandle* b = FileHandle.open(String.withCString("th_b.txt"), (u32)FILE_READ);
    i64 n = b == (FileHandle*)0 ? (i64)-1 : b.readAt((u64)0, &buf[0], (u32)15);
    if (n >= (i64)0)
        buf[n] = (u8)0;
    Stdio.printf("thread read %lld, through main's handle %lld; main read back %lld: %s\n",
                 c.got, c.viaShared, n, n >= (i64)0 ? (char*)&buf[0] : "-");
    a.close();
    if (b != (FileHandle*)0)
        b.close();
    return 0;
    }
