// Global data past what RIP-relative addressing reaches is refused on win64
// (#1739), where every global is in the image's data. Three 1 GB arrays put
// `after` past 2 GB; the sizes used to wrap and the link went through.
// xtc: target win64
// xtc: error "x86-64 code reaches its data within 2 GB, so it must stay under 1.75 GB"
#import "Stdio.xc"
u8 a1[1000000000];
u8 a2[1000000000];
u8 a3[1000000000];
u64 after[4];
i32 main(void)
{
    a1[0] = (u8)1; a2[0] = (u8)2; a3[0] = (u8)3; after[3] = (u64)5;
    Stdio.printf("%u %u %u %llu\n", (u32)a1[0], (u32)a2[0], (u32)a3[0], after[3]);
    return 0;
}
