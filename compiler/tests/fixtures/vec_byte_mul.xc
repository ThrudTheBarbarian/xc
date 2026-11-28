// vec_byte_mul — loops that multiply u8 and i8 arrays element by element. The
// vectoriser has a byte-lane multiply on arm64, arm9 and wasm32; x86-64 has
// none, so there the loop stays scalar (it used to fail to compile at -O2).
// 37 and 64 elements: long enough to run whole vectors and a remainder.
#import "Stdio.xc"
u8 a[64]; u8 b[64]; u8 c[64];
i8 x[37]; i8 y[37]; i8 z[37];
i32 main(void)
{
    for (u32 i = 0; i < 64; i++) { a[i] = (u8)(i + 1); b[i] = (u8)(i % 7 + 3); }
    for (u32 i = 0; i < 64; i++)
        c[i] = a[i] * b[i];
    u32 s = 0;
    for (u32 i = 0; i < 64; i++)
        s = s + c[i];
    for (u32 i = 0; i < 37; i++) { x[i] = (i8)(i - 18); y[i] = (i8)(5 - (i8)(i % 11)); }
    for (u32 i = 0; i < 37; i++)
        z[i] = x[i] * y[i] - x[i];
    i32 t = 0;
    for (u32 i = 0; i < 37; i++)
        t = t + z[i];
    Stdio.printf("%u %d\n", s, t);
    return 0;
}
