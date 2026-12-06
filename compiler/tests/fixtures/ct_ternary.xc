// ct_ternary — ternaries in a `:constantTime` function (#1040, rule 1): with
// pure arms they are lowered as Selects (both arms computed), nested, mixed
// widths, signed, float and bool results; an arm that loads or divides keeps
// its branch. Every result must be what the branches give.
#import "Stdio.xc"

i32 pick(i32 a, i32 b, u32 k) : constantTime
{
    i32 r = k == (u32)0 ? a : (k == (u32)1 ? b : a - b);
    i64 w = (u8)k < (u8)2 ? (i64)a * (i64)3 : (i64)b << 2;
    bool e = a < b ? k != (u32)0 : !(k == (u32)5);
    f64 f = k > (u32)1 ? (f64)a * 0.5 : -(f64)b;
    return r + (i32)w + (e ? 1000 : 0) + (i32)(f * 10.0);
}

i32 guarded(i32* p, i32 d, u32 k) : constantTime
{
    i32 x = p != (i32*)0 ? p[0] : -1;
    i32 y = d != 0 ? 100 / d : 0;
    return x + y + (i32)k;
}

i32 main(void)
{
    i32 v = 42;
    for (u32 k in 0..4)
        Stdio.printf("%d %d %d\n", pick(7, -3, k), guarded(&v, (i32)k, k), guarded((i32*)0, 0, k));
    return 0;
}
