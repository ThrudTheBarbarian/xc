// spdeflate.xc — a client of libSpLib that deflates too (std-provided.sh,
// #1695): first itself, then through the library, then itself again. Its
// own deflate filled its own copy of CoderDeflate's tables, and the
// library's code, reached through the shared vtable, read the library's
// empty ones: a crash.
#use Stdio
#import "Deflate.xc"
#import <SpLib>
u32 mine(u32 n)
    {
    u8* buf = new u8[n];
    for (u32 i = (u32)0; i < n; i++)
        buf[i] = (u8)((i * (u32)7) % (u32)13);
    Data* out = new Data();
    CoderDeflate.deflate(buf, n, (u8)6, out);
    return out.length();
    }
i32 main(void)
    {
    u32 a = mine((u32)100000);
    u32 b = SpLib.pack((u32)100000);
    u32 c = mine((u32)50000);
    printf("deflate: program %u, library %u, program again %u\n", a, b, c);
    return 0;
    }
