// #1322: a deferred GPU block that writes a whole array, then a block that
// reads the first half of it, where an earlier block also read that first
// half. Under XC_PAR=gpu the last block reads the array as it was BEFORE the
// whole-array write (about half the runs on arm64 macOS); XC_PAR_DEFER=0 and
// XC_PAR=cpu always print the same answer.
#import "Stdio.xc"
#import "Par.xc"

#define SIZE 524288

u32 hsh(u32* a)
{
    u32 h = (u32)2166136261;
    for (u32 i = 0; i < SIZE; i++) : serial
        h = (h ^ a[i]) * (u32)16777619;
    return h;
}

i32 main(void)
{
    u32* a = new u32[SIZE];
    u32* b = new u32[SIZE];
    u32* c = new u32[SIZE];
    u32* d = new u32[SIZE];
    for (u32 i = 0; i < SIZE; i++) : serial
    {
        a[i] = i * (u32)2654435761;
        b[i] = i * (u32)2654435765;
        c[i] = i;
        d[i] = (u32)0;
    }
    // Reads the first half of b.
    par first
    {
        for (u32 i in 0..SIZE / 2)
            c[i] = b[i] * a[i];
    }
    // The host touches c (waits for first).
    for (u32 i = 0; i < SIZE; i++) : serial
        c[i] = c[i] ^ (c[i] >> (u32)3);
    // Writes all of b; deferred.
    par whole
    {
        for (u32 i in 0..SIZE)
            b[i] = c[i] * (u32)0x9e3779b1 + (u32)7;
    }
    // Reads the first half of b again: must see whole's values.
    par again
    {
        for (u32 i in 0..SIZE / 2)
            d[i] = b[i] * a[i];
    }
    Stdio.printf("d %08x\n", hsh(d));
    return 0;
}
