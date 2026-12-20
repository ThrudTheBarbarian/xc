// Global data past 4 GB in total on arm64 macOS (#1780). Each array is under
// 1 GiB, so none is reserved at start-up (#646); together they are 4.5 GB.
// The zero-fill size wrapped at 32 bits, the image-end check (#1390) measured
// the wrapped size, and the program ran with its globals overlapping.
// xtc: target arm64-macos
// xtc: error "too close to the shared library region macOS and iOS map at 6 GB, so it could not start"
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
    a5[899999999] = (u8)3;
    after[3] = (u64)5;
    Stdio.printf("%u %u %llu\n", (u32)a1[0], (u32)a5[899999999], after[3]);
    return 0;
}
