// Global data past what adrp reaches is refused on arm64 Linux (#1519). Each
// array is under 4 GB, so none is refused on its own; together they put
// `after` and the runtime's data past 4 GB, the page offsets wrapped, and the
// link went through to an executable that crashed.
// xtc: target arm64-linux
// xtc: error "arm64 code reaches its data within 4 GB, so it must stay under 3.75 GB"
#import "Stdio.xc"
u8 first[3000000000];
u8 second[3000000000];
u64 after[4];
i32 main(void)
{
    first[0] = (u8)1;
    second[0] = (u8)3;
    after[3] = (u64)5;
    Stdio.printf("%u %u %llu\n", (u32)first[0], (u32)second[0], after[3]);
    return 0;
}
