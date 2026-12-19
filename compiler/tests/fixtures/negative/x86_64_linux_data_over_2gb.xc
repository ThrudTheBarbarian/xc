// Global data past what RIP-relative addressing reaches is refused on x86-64
// (#1739). Each array is under 2 GB, so each stays in the data the code
// reaches with a 32-bit displacement (an array over 2 GB is reached through
// its GOT slot instead, #646); together they put `after` past 2 GB.
// xtc: target x86_64-linux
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
