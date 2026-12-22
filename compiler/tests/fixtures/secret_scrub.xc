// secret_scrub.xc — a function holding a `secret:` zeroes its whole frame
// before it returns (#1605), so values made from the secret in ordinary
// locals and spills do not outlive the call. small() keeps 32 words made from
// its secret parameter in a plain local array (a frame under 1 KB: straight-
// line stores clear it), big() keeps 400 (past 1 KB: a loop clears it). Each
// lets the array's address escape, and the caller reads it straight after
// the return: no word made from the secret may be left. Without `secret:`
// all 32 and 400 are still there.
//
//xtc-na: xt6502 — no frame scrub there (its locals live in zero page, not in a frame)
#import "Stdio.xc"

u32* gFrame;

u32 small(secret: u32 k)
{
    u32 tmp[32];
    for (u32 i = 0; i < 32; i++)
        tmp[i] = k + i;
    gFrame = &tmp[0];
    u32 s = 0;
    for (u32 i = 0; i < 32; i++)
        s = s ^ tmp[i];
    return s & 1;
}

u32 big(secret: u32 k)
{
    u32 tmp[400];
    for (u32 i = 0; i < 400; i++)
        tmp[i] = k + (i & 255);
    gFrame = &tmp[0];
    u32 s = 0;
    for (u32 i = 0; i < 400; i++)
        s = s ^ tmp[i];
    return s & 1;
}

i32 main(void)
{
    // The scans are written out here, not in a function: a call between the
    // return and the read would put its own frame over the one being read.
    u32 r1 = small(0x5EC12E00);
    u32 l1 = 0;
    for (u32 i = 0; i < 32; i++)
        if ((gFrame[i] & 0xFFFFFF00) == 0x5EC12E00)
            l1++;
    u32 r2 = big(0x5EC12E00);
    u32 l2 = 0;
    for (u32 i = 0; i < 400; i++)
        if ((gFrame[i] & 0xFFFFFF00) == 0x5EC12E00)
            l2++;
    Stdio.printf("small %u left %u, big %u left %u\n", r1, l1, r2, l2);
    return 0;
}
