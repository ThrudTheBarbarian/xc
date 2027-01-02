// tests/par/auto-small.sh (#2235): small nests of counted loops, spelled as
// hot arithmetic spells them (cast bounds, `i = i + 1` steps), stay loops
// under --par-style=auto, as the plain spelling always did.
#import "Foundation.xc"
i64 t[31];
void mul(i64* a, i64* b)
    {
    for (u32 i = (u32)0; i < (u32)31; i = i + (u32)1)
        t[i] = (i64)0;
    for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
        for (u32 j = (u32)0; j < (u32)16; j = j + (u32)1)
            t[i + j] = t[i + j] + a[i] * b[j];
    for (u32 i = (u32)0; i < (u32)16; i += (u32)1)
        for (u32 j = 0; j < 16; j++)
            t[i + j] = t[i + j] + a[i];
    }
i32 main()
    {
    i64* a = new i64[16];
    i64* b = new i64[16];
    for (u32 i = 0; i < 16; i++)
        {
        a[i] = (i64)i + 1;
        b[i] = (i64)(16 - i);
        }
    for (i32 k = 0; k < 1000; k++)
        mul(a, b);
    Stdio.printf("%ld %ld\n", t[15], t[30]);
    return 0;
    }
