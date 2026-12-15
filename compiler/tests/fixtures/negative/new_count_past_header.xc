// xtc: error "a heap array holds at most 4294967295 elements on this target"
// xtc: target atarist
// A constant count past what the allocator's count argument carries is
// refused (#1582): 32 bits on m68k, where it used to wrap without a word.
#import "Stdio.xc"

i32 main(void)
    {
    u8* a = new u8[5000000000];
    Stdio.printf("%u\n", (u32)a[0]);
    return 0;
    }
