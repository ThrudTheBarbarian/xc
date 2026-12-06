// ct_annotation — `:constantTime` on a function and on a static method
// (#1040). The annotation is accepted without a warning and the code runs
// as it reads; the rules it brings are checked rule by rule elsewhere.
#import "Stdio.xc"

u32 ctSelect(u32 a, u32 b, u32 bit) : constantTime
{
    u32 m = (u32)0 - (bit & (u32)1);
    return (a & m) | (b & ~m);
}

class Ct
{
    static bool equal(u8* x, u8* y, u32 n) : constantTime
    {
        u8 d = (u8)0;
        for (u32 i in 0..n)
            d = d | (x[i] ^ y[i]);
        return d == (u8)0;
    }
}

i32 main(void)
{
    u8 k1[4] = { 1, 2, 3, 4 };
    u8 k2[4] = { 1, 2, 3, 5 };
    Stdio.printf("%u %u\n", ctSelect((u32)7, (u32)9, (u32)1), ctSelect((u32)7, (u32)9, (u32)0));
    Stdio.printf("%d %d\n", (i32)Ct.equal(k1, k1, (u32)4), (i32)Ct.equal(k1, k2, (u32)4));
    return 0;
}
