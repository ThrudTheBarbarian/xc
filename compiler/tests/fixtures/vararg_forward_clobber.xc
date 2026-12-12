// A variadic that makes a variadic call of its own and also forwards its
// `...` (private:docs/bugs/050). Each call packs its tail in an area of its
// caller's frame (#1315), so the inner printf's arguments and the ones being
// forwarded never share storage: both print in full.
#import "Foundation.xc"
#import "Stdio.xc"

void logIt(string fmt, ...)
{
    Stdio.printf("[%d] ", (u16)9);   // its own pack area
    Stdio.printf(fmt, ...);          // logIt's caller's, passed on
}

i32 main(void)
{
    logIt("a=%d b=%d\n", (u16)222, (u16)333);
    return 0;
}
