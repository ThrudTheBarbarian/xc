//xtc-flags: expect=sema-error
// An instance variable's initialiser would not run: a new instance starts
// zero-filled and init() sets it up. It was accepted and silently dropped
// (#859), so `new C().n` read 0; now it is refused, saying where the value
// goes. A static's initialiser runs, once, and is allowed.
// Refused: ivar 'n' of 'C' has an initialiser, which would not run
#import "Stdio.xc"

class C
{
    static i32 count = 5;
    i32 n = 7;
    f64 w;
    void init(void) { w = 0.25; }
}

i32 main(void)
{
    C* c = new C();
    Stdio.printf("%d %f\n", c.n, c.w);
    return 0;
}
