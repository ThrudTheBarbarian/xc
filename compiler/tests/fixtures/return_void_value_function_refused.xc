//xtc-flags: expect=sema-error
// A function returning i32 that returns the value of a void call (#1492).
// Refused: a void value is returned from a function returning i32
#import "Stdio.xc"

void h(void)
    {
    }

i32 k(void)
    {
    return h();
    }

i32 main(void)
    {
    return k();
    }
