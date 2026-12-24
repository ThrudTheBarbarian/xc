// secret_arena.xc — many secret blocks alive at once (#1605): on the hosts
// their pages are locked in memory, and a page several 64-byte blocks share
// is counted, so it stays locked until the last of them is freed. Every
// block is still wiped when it is freed: nothing it held is left past the
// allocator's own bookkeeping. A plain block between each two keeps every
// page in use while the freed ones are read (an allocator may give an empty
// page back).
//
//xtc-na: xt6502 — no secret arrays there (its heap is its own allocator)
#import "Stdio.xc"
#import "Memory.xc"
i32 main(void)
{
    pointer* keep = (pointer*)Memory.secretBytes((u64)(300 * 8));
    pointer* plain = (pointer*)new u8[300 * 8];
    for (u32 i = 0; i < 300; i++)
    {
        plain[i] = (pointer)new u8[64];
        u8* b = Memory.secretBytes((u64)64);
        for (u32 j = 0; j < 64; j++)
            b[j] = (u8)0xC5;
        keep[i] = (pointer)b;
    }
    u32 left = 0;
    for (u32 i = 0; i < 300; i++)
    {
        u8* b = (u8*)keep[i];
        delete b;
        for (u32 j = 16; j < 64; j++)
            if (b[j] == (u8)0xC5)
                left++;
    }
    for (u32 i = 0; i < 300; i++)
    {
        u8* q = (u8*)plain[i];
        delete q;
    }
    Stdio.printf("bytes left %u\n", left);
    return 0;
}
