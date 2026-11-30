// stacked_narrow_params.xc — narrow parameters passed on the stack (#845).
//
// After the eight argument registers, arm64 macOS packs each argument at its
// own size, so a bool or a byte sits at a byte offset beside its neighbours.
// They were read with a 4-byte load: that took in the next arguments' bytes,
// and with a frame over 255 bytes the load at an odd offset had no encoding
// and the build failed. Each is read at its own size now, signed ones
// extended. Big frame and small frame, with non-zero neighbours.
#import "Stdio.xc"

class K
{
    static u64 big(pointer a, pointer b, pointer c, u64 mn, u32 kk, u32 lda, u32 ldb, u32 ldc,
                   u32 esz, bool held, bool vec)
    {
        u64 t[40];
        for (u32 i = 0; i < 40; i++)
            t[i] = (u64)i * mn;
        return t[kk % 40] + (held ? 1 : 0) + (vec ? 2 : 0) + (u64)lda + (u64)esz;
    }
}

i64 small(i64 r0, i64 r1, i64 r2, i64 r3, i64 r4, i64 r5, i64 r6, i64 r7,
          bool b, u8 x, i8 y, u16 h, i16 g, bool z)
{
    return (b ? (i64)1000 : (i64)0) + (i64)x * (i64)10 + (i64)y + (i64)h * (i64)100000 + (i64)g * (i64)1000000
           + (z ? (i64)7 : (i64)0) + r0 + r7;
}

i32 main(void)
{
    Stdio.printf("%lu\n", K.big((pointer)0, (pointer)0, (pointer)0, 3, 5, 1, 1, 1, 4, true, false));
    Stdio.printf("%ld\n", small(1, 2, 3, 4, 5, 6, 7, 8, true, (u8)200, (i8)-5, (u16)65535, (i16)-3, true));
    Stdio.printf("%ld\n", small(0, 0, 0, 0, 0, 0, 0, 0, false, (u8)255, (i8)127, (u16)1, (i16)32767, false));
    return 0;
}
