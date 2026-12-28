// stpuse.xc — a client of libStpLib that imports Sort.xc itself
// (std-private.sh, #1674): it sees the library's class and uses the
// library's copy, as with any file a library provides.
#import "Stdio.xc"
#import <StpLib>
#import "Sort.xc"
i16 descending(u16 a, u16 b) { return (i16)((i32)b - (i32)a); }
i32 main(void)
    {
    u16* buf = new u16[100];
    for (u32 i = (u32)0; i < (u32)100; i++)
        buf[i] = (u16)((i * (u32)7) % (u32)13 + (u32)1);
    Sort.qsort(buf, (u16)100, &descending);
    Stdio.printf("program %u, library %u\n", (u32)buf[0], StpLib.first((u32)100));
    return 0;
    }
