// ct_compare.xc — every integer comparison in a :constantTime function, at
// 8, 16, 32 and 64 bits, signed and unsigned, over boundary pairs (zero, one,
// the largest value, both sides of the sign bit). On xt6502 these compile
// without a branch (#1151); the results must be those of every other target.
#import "Stdio.xc"
u32 cmp8(u8 a, u8 b) :constantTime
{
    i8 sa = (i8)a;
    i8 sb = (i8)b;
    return (a == b ? (u32)1 : (u32)0) | (a != b ? (u32)2 : (u32)0) | (a < b ? (u32)4 : (u32)0) | (a <= b ? (u32)8 : (u32)0)
         | (a > b ? (u32)16 : (u32)0) | (a >= b ? (u32)32 : (u32)0) | (sa < sb ? (u32)64 : (u32)0) | (sa <= sb ? (u32)128 : (u32)0)
         | (sa > sb ? (u32)256 : (u32)0) | (sa >= sb ? (u32)512 : (u32)0);
}
u32 cmp16(u16 a, u16 b) :constantTime
{
    i16 sa = (i16)a;
    i16 sb = (i16)b;
    return (a == b ? (u32)1 : (u32)0) | (a != b ? (u32)2 : (u32)0) | (a < b ? (u32)4 : (u32)0) | (a <= b ? (u32)8 : (u32)0)
         | (a > b ? (u32)16 : (u32)0) | (a >= b ? (u32)32 : (u32)0) | (sa < sb ? (u32)64 : (u32)0) | (sa <= sb ? (u32)128 : (u32)0)
         | (sa > sb ? (u32)256 : (u32)0) | (sa >= sb ? (u32)512 : (u32)0);
}
u32 cmp32(u32 a, u32 b) :constantTime
{
    i32 sa = (i32)a;
    i32 sb = (i32)b;
    return (a == b ? (u32)1 : (u32)0) | (a != b ? (u32)2 : (u32)0) | (a < b ? (u32)4 : (u32)0) | (a <= b ? (u32)8 : (u32)0)
         | (a > b ? (u32)16 : (u32)0) | (a >= b ? (u32)32 : (u32)0) | (sa < sb ? (u32)64 : (u32)0) | (sa <= sb ? (u32)128 : (u32)0)
         | (sa > sb ? (u32)256 : (u32)0) | (sa >= sb ? (u32)512 : (u32)0);
}
u32 cmp64(u64 a, u64 b) :constantTime
{
    i64 sa = (i64)a;
    i64 sb = (i64)b;
    return (a == b ? (u32)1 : (u32)0) | (a != b ? (u32)2 : (u32)0) | (a < b ? (u32)4 : (u32)0) | (a <= b ? (u32)8 : (u32)0)
         | (a > b ? (u32)16 : (u32)0) | (a >= b ? (u32)32 : (u32)0) | (sa < sb ? (u32)64 : (u32)0) | (sa <= sb ? (u32)128 : (u32)0)
         | (sa > sb ? (u32)256 : (u32)0) | (sa >= sb ? (u32)512 : (u32)0);
}
// Against a constant, which the compare takes as an immediate.
u32 cmpImm(u32 a) :constantTime
{
    return (a == (u32)1000 ? (u32)1 : (u32)0) | (a < (u32)1000 ? (u32)2 : (u32)0) | (a > (u32)1000 ? (u32)4 : (u32)0)
         | ((i32)a < (i32)-5 ? (u32)8 : (u32)0) | ((i32)a >= (i32)-5 ? (u32)16 : (u32)0);
}
u8 v8[6] = { 0, 1, 127, 128, 255, 200 };
u16 v16[6] = { 0, 1, 32767, 32768, 65535, 4660 };
u32 v32[6] = { 0, 1, 2147483647, 2147483648, 4294967295, 1000 };
u64 v64[6] = { 0, 1, 9223372036854775807, 9223372036854775808, 18446744073709551615, 4294967296 };
i32 main(void)
{
    u32 h8 = (u32)0;
    u32 h16 = (u32)0;
    u32 h32 = (u32)0;
    u32 h64 = (u32)0;
    for (i32 i = 0; i < 6; i++)
        for (i32 j = 0; j < 6; j++)
        {
            h8 = h8 * (u32)31 + cmp8(v8[i], v8[j]);
            h16 = h16 * (u32)31 + cmp16(v16[i], v16[j]);
            h32 = h32 * (u32)31 + cmp32(v32[i], v32[j]);
            h64 = h64 * (u32)31 + cmp64(v64[i], v64[j]);
        }
    Stdio.printf("8: %lu\n16: %lu\n32: %lu\n64: %lu\n", h8, h16, h32, h64);
    Stdio.printf("pairs: %lu %lu %lu\n", cmp32((u32)3, (u32)5), cmp32((u32)5, (u32)3), cmp32((u32)4294967295, (u32)1));
    Stdio.printf("imm: %lu %lu %lu %lu\n", cmpImm((u32)999), cmpImm((u32)1000), cmpImm((u32)1001), cmpImm((u32)4294967290));
    return 0;
}
