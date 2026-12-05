// A constant narrowed and then widened keeps the value of its own type when
// it is folded into a compare: (u16)(i8)-108 is 65428 wherever it is read.
#import "Stdio.xc"

u16 n16(void) { return (u16)((i8)((u32)1205002638)); }
u32 n32(void) { return (u32)((i16)-5); }
u8  n8(void)  { return (u8)((i8)-1); }
u32 n32b(void) { return (u32)((i8)-128); }
i16 s16(void) { return (i16)((u8)200); }
i32 s32(void) { return (i32)((u16)((i8)-2)); }
u64 n64(void) { return (u64)((u32)((i8)-3)); }

i32 same16(u16 x, i64 y) { return (x != x) ? (i32)y : (i32)104; }
i32 same8(u8 x) { return (x == x) ? (i32)1 : (i32)0; }
i32 less16(u16 x) { return (x < (u16)((i8)-108)) ? (i32)1 : (i32)2; }
i32 less32(u32 x) { return (x > (u32)((i16)-7)) ? (i32)1 : (i32)2; }
i32 lessS(i16 x) { return (x < (i16)((u8)200)) ? (i32)1 : (i32)2; }

i32 main(void)
{
    Stdio.printf("n16 %d %u\n", (n16() != n16()) ? 1 : 0, (u32)n16());
    Stdio.printf("n32 %d %d\n", (n32() == n32()) ? 1 : 0, (n32() == (u32)4294967291) ? 1 : 0);
    Stdio.printf("n8 %d %d\n", (n8() == n8()) ? 1 : 0, (n8() == (u8)255) ? 1 : 0);
    Stdio.printf("n32b %d %d\n", (n32b() == (u32)4294967168) ? 1 : 0, (n32b() > (u32)0x7FFFFFFF) ? 1 : 0);
    Stdio.printf("s16 %d %d\n", (s16() == (i16)200) ? 1 : 0, (s16() > (i16)0) ? 1 : 0);
    Stdio.printf("s32 %d %d\n", (s32() == (i32)65534) ? 1 : 0, (s32() > (i32)0) ? 1 : 0);
    Stdio.printf("n64 %d\n", (n64() == (u64)4294967293) ? 1 : 0);

    Stdio.printf("same16 %d %d\n", same16((u16)((i8)-8), (i64)21792), same16((u16)65528, (i64)21792));
    Stdio.printf("same8 %d\n", same8((u8)((i8)-100)));
    Stdio.printf("less16 %d %d %d\n", less16((u16)0xFFFF), less16((u16)65428), less16((u16)65427));
    Stdio.printf("less32 %d %d\n", less32((u32)0xFFFFFFFF), less32((u32)4294967289));
    Stdio.printf("lessS %d %d\n", lessS((i16)199), lessS((i16)200));

    u16 v0 = (u16)1;
    for (i16 i = (i16)0; i < (i16)5; i = i + (i16)1) :unroll { v0 = (u16)((i8)-124); }
    Stdio.printf("unroll %d %d %u\n", (v0 < v0) ? 1 : 2, (v0 == v0) ? 1 : 2, (u32)v0);

    u8 w = (u8)0;
    for (i32 i = 0; i < 3; i = i + 1) :unroll { w = (u8)((i16)-56); }
    Stdio.printf("unroll8 %d %u\n", (w != w) ? 1 : 2, (u32)w);

    i8 s0 = (i8)-3;
    u16 a = (u16)s0 | (u16)2;
    Stdio.printf("or %d %u\n", (a > (u16)s0) ? 1 : 0, (u32)a);

    u16 x = (u16)0xFFFF;
    Stdio.printf("local %d %d\n", (x < (u16)((i8)-108)) ? 1 : 2, (x >= (u16)((i8)-1)) ? 1 : 2);
    return 0;
}
