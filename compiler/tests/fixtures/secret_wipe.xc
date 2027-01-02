// secret_wipe.xc — a `secret:` local and parameter are wiped when their scope
// ends (#1605): on falling off the end of a function, on a `return` from
// inside a loop, on a `break`, and for a parameter. Each one's address escapes
// into a global first, so the program can read the storage straight after the
// call returns: every byte must be zero. Without `secret:` the values are
// still there (16 bytes left, the pin 77, the loop's 1001).
#import "Stdio.xc"
u8* gLeak;
u32* gLeak2;
u32* gLeak3;
void fill(void)
{
    secret: u8 key[16];
    for (u32 i = 0; i < 16; i++)
        key[i] = (u8)(i + 1);
    gLeak = &key[0];
}
u32 early(secret: u32 pin, u32 n)
{
    gLeak2 = &pin;
    for (u32 i = 0; i < n; i++)
    {
        secret: u32 t = pin + i;
        if (i == 2)
            return t;
    }
    return 0;
}
u32 brk(u32 n)
{
    u32 seen = 0;
    for (u32 i = 0; i < n; i++)
    {
        secret: u32 t = 1000 + i;
        gLeak3 = &t;
        seen = seen + 1;
        if (i == 1)
            break;
    }
    return seen;
}
u32* gLeak4;
// Read back inside the function, after the inner scope has ended but before
// the function returns and its frame is zeroed (#2234): zero only if the
// scalar's scope-exit store survived the optimiser.
u32 inner(void)
{
    u32* p = (u32*)0;
    {
        secret: u32 t = 77;
        p = &t;
        gLeak4 = p;
    }
    return declassify(*p);
}
// The same for an inner scope of a :constantTime function: the loop body's
// scalar wipe must survive at -O3, not wait for the frame zeroing at return.
u32 ctInner(secret: u32 k) : constantTime
{
    u32* p = (u32*)0;
    for (u32 i = 0; i < 3; i++)
    {
        secret: u32 t = k + i;
        p = &t;
    }
    return declassify(*p);
}
i32 main(void)
{
    fill();
    u32 nz = 0;
    for (u32 i = 0; i < 16; i++)
        if (gLeak[i] != 0)
            nz++;
    u32 r = early(77, 5);
    u32 p = *gLeak2;
    u32 b = brk(5);
    u32 t = *gLeak3;
    u32 w = inner();
    u32 c = ctInner(4);
    Stdio.printf("key bytes left %u, early %u, pin left %u, break %u left %u, inner left %u, ct inner left %u\n", nz, r, p, b, t, w, c);
    return 0;
}
