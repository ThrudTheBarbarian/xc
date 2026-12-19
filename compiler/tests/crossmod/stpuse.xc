// stpuse.xc — a client of libStpLib that imports Sha512.xc itself
// (std-private.sh, #1674): it sees the library's class and uses the
// library's copy, as with any file a library provides.
#import "Stdio.xc"
#import <StpLib>
#import "Sha512.xc"
i32 main(void)
    {
    u8* buf = new u8[100];
    for (u32 i = (u32)0; i < (u32)100; i++)
        buf[i] = (u8)((i * (u32)7) % (u32)13);
    u8* out = new u8[64];
    Sha512.into(out, buf, (u32)100);
    Stdio.printf("program %u, library %u\n", (u32)out[0], StpLib.first((u32)100));
    return 0;
    }
