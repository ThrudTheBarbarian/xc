// A 68030 program past the ±2 GB its d32(pc) addressing reaches is refused
// (#1739). A .space over 2 GB read as negative, took no room, and the next
// label sat inside it.
// xtc: target 68030
// xtc: error "a 68020 or later reaches its data within 2 GB, so its code and data must stay under 1.75 GB"
#import "Stdio.xc"
u8 first[3000000000];
u8 second[3000000000];
u64 after[4];
i32 main(void)
{
    first[0] = (u8)1; second[0] = (u8)3; after[3] = (u64)5;
    Stdio.printf("%u %u %u\n", (u32)first[0], (u32)second[0], (u32)after[3]);
    return 0;
}
