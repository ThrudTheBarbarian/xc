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
    Stdio.printf("key bytes left %u, early %u, pin left %u, break %u left %u\n", nz, r, p, b, t);
    return 0;
}
