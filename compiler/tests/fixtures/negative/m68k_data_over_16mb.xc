// A 68000 program larger than its 24-bit address space is refused (#1739).
// xtc: target atarist
// xtc: error "a 68000 addresses 16 MB, so its code and data must stay under 16 MB"
#import "Stdio.xc"
u8 big[20000000];
u32 after[2];
i32 main(void)
{
    big[19999999] = (u8)7; after[1] = (u32)9;
    Stdio.printf("%u %u\n", (u32)big[19999999], after[1]);
    return 0;
}
