// secret_array.xc — `new` into a `secret:` local makes a secret array (#1605):
// its element-dealloc slot holds a wipe, which every runtime runs on each
// element before it frees the block, so the array is wiped when freed. Both
// forms are checked, a declaration's initialiser (bytes) and an assignment
// (words); straight after the delete, nothing the array held is left past
// the allocator's own bookkeeping. Without `secret:` all 48 bytes and 12
// words are still there.
//
//xtc-na: xt6502 — no secret arrays there (its heap is its own allocator)
#import "Stdio.xc"
u8* gAlias;
u32* gAlias2;
void one(void)
{
    secret: u8* k = new u8[64];
    for (u32 i = 0; i < 64; i++)
        k[i] = (u8)(0xA0 + i);
    gAlias = k;
    delete k;
}
void two(void)
{
    secret: u32* w;
    w = new u32[16];
    for (u32 i = 0; i < 16; i++)
        w[i] = 0x5EC12E00 + i;
    gAlias2 = w;
    delete w;
}
i32 main(void)
{
    one();
    u32 left = 0;
    for (u32 i = 16; i < 64; i++)
        if (gAlias[i] >= 0xA0)
            left++;
    two();
    u32 left2 = 0;
    for (u32 i = 4; i < 16; i++)
        if ((gAlias2[i] & 0xFFFFFF00) == 0x5EC12E00)
            left2++;
    Stdio.printf("bytes left %u, words left %u\n", left, left2);
    return 0;
}
