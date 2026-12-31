#import "Foundation.xc"
#import "Files.xc"

// tests/driver/files-readdata.sh (#2154): Files.readData reads straight into
// the Data it returns. argv: a 1 MB file, a FIFO carrying a 2 MB file (no
// size, so the buffer grows many times), and a directory.

extern i32 getrusage(i32 who, pointer usage);

// The process's peak resident size, in bytes.
i64 peak()
    {
    u8 r[256];
    for (u32 i = 0; i < 256; i++)
        r[i] = (u8)0;
    getrusage(0, (pointer)&r[0]);
    i64 m = *(i64*)(pointer)&r[32];   // ru_maxrss, after two timevals
#if OS_linux
    m = m * 1024;                    // kilobytes there, bytes on macOS
#endif
    return m;
    }

// Times the marker "XC-SECRET-2154-" is found in n bytes at p.
u32 marks(u8* p, u32 n)
    {
    u8* m = (u8*)"XC-SECRET-2154-";
    u32 c = 0;
    for (u32 i = 0; i + 15 <= n; i++)
        {
        bool hit = true;
        for (u32 k = 0; k < 15 && hit; k++)
            if (p[i + k] != m[k])
                hit = false;
        if (hit)
            c++;
        }
    return c;
    }

u32 readSecret(String* path)
    {
    secret: Data* s = Files.readData(path);
    if (s == (Data*)0)
        return 0;
    return marks(s.bytes(), s.length());
    }

i32 main(i32 argc, u8** argv)
    {
    if (argc < 4)
        return 2;
    String* big = String.withCString(argv[1]);
    // 1. No copy left behind: 200 reads of the 1 MB file, the peak flat.
    for (u32 i = 0; i < 5; i++)
        Files.readData(big);
    i64 p0 = peak();
    u32 n = 0;
    for (u32 i = 0; i < 200; i++)
        {
        Data* d = Files.readData(big);
        n = n + (d != (Data*)0 && d.length() == (u32)1048576 ? (u32)1 : (u32)0);
        }
    i64 grew = peak() - p0;
    Stdio.printf("reads %u, %s\n", n, grew < (i64)64 * (i64)1048576 ? "peak flat" : "PEAK GREW");
    // 2. Through the FIFO into a secret Data: every marker read, then none
    // left in the memory its growth freed.
    u32 seen = readSecret(String.withCString(argv[2]));
    u32 left = 0;
    for (u32 sz = 4096; sz <= (u32)4194304; sz = sz * 2)
        for (u32 k = 0; k < 4; k++)
            {
            u8* b = new u8[sz];
            left = left + marks(b, sz);
            delete b;
            }
    Stdio.printf("fifo markers %u, left in freed memory %u\n", seen, left);
    // 3. A read error (a directory): null.
    Stdio.printf("directory: %s\n", Files.readData(String.withCString(argv[3])) == (Data*)0 ? "null" : "DATA");
    return 0;
    }
