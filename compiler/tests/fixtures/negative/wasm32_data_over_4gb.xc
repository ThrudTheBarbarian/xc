// Global data past wasm32's 4 GB memory is refused (#1739). Two 3 GB arrays
// wrapped the data's 32-bit end, so `after` was placed inside the first.
// xtc: target wasm32
// xtc: error "wasm32 memory is 4 GB (1 GB for a program that starts threads), so the data must stay under 3.75 GB"
#import "Stdio.xc"
u8 first[3000000000];
u8 second[3000000000];
u64 after[4];
i32 main(void)
{
    first[0] = (u8)1; second[0] = (u8)3; after[3] = (u64)5;
    Stdio.printf("%u %u %llu\n", (u32)first[0], (u32)second[0], after[3]);
    return 0;
}
