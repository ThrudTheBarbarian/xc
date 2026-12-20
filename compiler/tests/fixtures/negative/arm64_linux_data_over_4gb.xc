// Global data past what adrp reaches is refused on arm64 Linux (#1519). Each
// array is under 1 GiB, so each stays in the data the code reaches directly
// (one of 1 GiB or more is laid after all other data and reached through its
// GOT slot, #646); together they put `after` and the runtime's data past 4 GB.
// The page offsets wrapped, and the link went through to an executable that
// crashed.
// xtc: target arm64-linux
// xtc: error "arm64 code reaches its data within 4 GB, so it must stay under 3.75 GB"
#import "Stdio.xc"
u8 a1[900000000];
u8 a2[900000000];
u8 a3[900000000];
u8 a4[900000000];
u8 a5[900000000];
u64 after[4];
i32 main(void)
{
    a1[0] = (u8)1;
    a5[0] = (u8)3;
    after[3] = (u64)5;
    Stdio.printf("%u %u %llu\n", (u32)a1[0], (u32)a5[0], after[3]);
    return 0;
}
