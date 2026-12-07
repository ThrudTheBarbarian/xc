// par_auto_throw_loop — a for loop whose body throws, in a `throws` function,
// built with the default --par-style=auto (#1072): the loop stays a loop, so
// the throw is the function's own and the caller catches it. It did not
// build: the loop was taken as a par block, whose work items cannot throw.
#import "Stdio.xc"
#import "Error.xc"

class LoopErr <Error>
{
    u16 code;
    String* message(void) { return (String*)0; }
    void init(u16 c) { code = c; }
}

u16 find(u16 b) throws
{
    for (u16 i in 0..8)
    {
        if (i == b) throw new LoopErr(i);
    }
    return b;
}

u16 sum(u16 n) throws
{
    u16 s = (u16)0;
    for (u16 i = (u16)0; i < n; i = i + (u16)1)
    {
        if (i > (u16)100) throw new LoopErr(i);
        s = s + i;
    }
    return s;
}

i32 main(void)
{
    u16 r = (u16)0;
    try { r = find((u16)2); } catch (LoopErr e) { r = (u16)(90 + e.code); }
    u16 q = (u16)0;
    try { q = find((u16)9); } catch (e) { q = (u16)1; }
    u16 s = (u16)0;
    try { s = sum((u16)10); } catch (e) { s = (u16)1; }
    Stdio.printf("%u %u %u\n", (u32)r, (u32)q, (u32)s);
    return 0;
}
