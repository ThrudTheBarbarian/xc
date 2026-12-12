// A variadic that reads its arguments and calls another variadic while it
// does. Each variadic call packs its tail in an area of its caller's frame
// (#1315), so the inner call overwrites nothing and the program is valid on
// every target. It used to be refused where one shared buffer carried every
// call's arguments.
#import "Foundation.xc"
#import "Stdio.xc"

void report(string tag, u32 v)
{
    Stdio.printf("%s %lu\n", tag, v);
}

void sumAll(string tag, ...)
{
    u8 ap;
    va_start(ap);
    u32 total = 0;
    for (u32 i = 0; i < 3; i++)
    {
        u32 v = va_arg_u32(ap);
        report(tag, v);
        Stdio.printf("  seen %lu\n", i + 1);
        total = total + v;
    }
    va_end(ap);
    report("total", total);
}

// Recursion through the variadic itself is fine too: each call has its own
// argument area.
u32 depth(u32 n, ...)
{
    u8 ap;
    va_start(ap);
    u32 extra = va_arg_u32(ap);
    va_end(ap);
    if (n == 0)
        return extra;
    return extra + depth(n - 1, extra + 1);
}

i32 main(void)
{
    sumAll("arg", (u32)111, (u32)222, (u32)333);
    Stdio.printf("depth %lu\n", depth(3, (u32)10));
    return 0;
}
