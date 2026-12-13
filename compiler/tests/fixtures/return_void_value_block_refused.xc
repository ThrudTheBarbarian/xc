//xtc-flags: expect=sema-error
// A block returning u32 that returns the value of a void call (#1492).
// Refused: a void value is returned from a function returning u32
#import "Stdio.xc"

void h(void)
    {
    }

i32 main(void)
    {
    block b u32(u16 x) = { return h(); }
    Stdio.printf("%u\n", b((u16)2));
    return 0;
    }
