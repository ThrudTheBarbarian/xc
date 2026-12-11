// strength_mul_add: a multiply by 2^j - 1 or 2^j + 1 that feeds an add (#1321).
// Where the multiplied value is carried around the loop through the add
// (h = h * C + x, either order), xcc computes (x - h) + (h << j) or
// (x + h) + (h << j); a running sum of products (acc = acc + x * C) keeps its
// multiply. Every result must equal the wrapping product and sum, for each
// integer width, signed and unsigned, and constants up to the width's edge.
// Generated; the expected output comes from the same loops in C, unsigned.
#import "Stdio.xc"

u64 gIn[61];
u8 f_u8_3_0(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u8)3 + (u8)gIn[i];
    return h;
    }
u8 f_u8_3_1(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u8)gIn[i] + h * (u8)3;
    return h;
    }
u8 f_u8_3_2(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u8)gIn[i] * (u8)3;
    return h;
    }
u8 f_u8_5_0(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u8)5 + (u8)gIn[i];
    return h;
    }
u8 f_u8_5_1(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u8)gIn[i] + h * (u8)5;
    return h;
    }
u8 f_u8_5_2(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u8)gIn[i] * (u8)5;
    return h;
    }
u8 f_u8_31_0(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u8)31 + (u8)gIn[i];
    return h;
    }
u8 f_u8_31_1(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u8)gIn[i] + h * (u8)31;
    return h;
    }
u8 f_u8_31_2(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u8)gIn[i] * (u8)31;
    return h;
    }
u8 f_u8_33_0(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u8)33 + (u8)gIn[i];
    return h;
    }
u8 f_u8_33_1(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u8)gIn[i] + h * (u8)33;
    return h;
    }
u8 f_u8_33_2(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u8)gIn[i] * (u8)33;
    return h;
    }
u8 f_u8_127_0(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u8)127 + (u8)gIn[i];
    return h;
    }
u8 f_u8_127_1(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u8)gIn[i] + h * (u8)127;
    return h;
    }
u8 f_u8_127_2(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u8)gIn[i] * (u8)127;
    return h;
    }
u8 f_u8_129_0(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u8)129 + (u8)gIn[i];
    return h;
    }
u8 f_u8_129_1(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u8)gIn[i] + h * (u8)129;
    return h;
    }
u8 f_u8_129_2(void)
    {
    u8 h = (u8)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u8)gIn[i] * (u8)129;
    return h;
    }
u16 f_u16_3_0(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u16)3 + (u16)gIn[i];
    return h;
    }
u16 f_u16_3_1(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u16)gIn[i] + h * (u16)3;
    return h;
    }
u16 f_u16_3_2(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u16)gIn[i] * (u16)3;
    return h;
    }
u16 f_u16_5_0(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u16)5 + (u16)gIn[i];
    return h;
    }
u16 f_u16_5_1(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u16)gIn[i] + h * (u16)5;
    return h;
    }
u16 f_u16_5_2(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u16)gIn[i] * (u16)5;
    return h;
    }
u16 f_u16_31_0(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u16)31 + (u16)gIn[i];
    return h;
    }
u16 f_u16_31_1(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u16)gIn[i] + h * (u16)31;
    return h;
    }
u16 f_u16_31_2(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u16)gIn[i] * (u16)31;
    return h;
    }
u16 f_u16_33_0(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u16)33 + (u16)gIn[i];
    return h;
    }
u16 f_u16_33_1(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u16)gIn[i] + h * (u16)33;
    return h;
    }
u16 f_u16_33_2(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u16)gIn[i] * (u16)33;
    return h;
    }
u16 f_u16_127_0(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u16)127 + (u16)gIn[i];
    return h;
    }
u16 f_u16_127_1(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u16)gIn[i] + h * (u16)127;
    return h;
    }
u16 f_u16_127_2(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u16)gIn[i] * (u16)127;
    return h;
    }
u16 f_u16_129_0(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u16)129 + (u16)gIn[i];
    return h;
    }
u16 f_u16_129_1(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u16)gIn[i] + h * (u16)129;
    return h;
    }
u16 f_u16_129_2(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u16)gIn[i] * (u16)129;
    return h;
    }
u16 f_u16_255_0(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u16)255 + (u16)gIn[i];
    return h;
    }
u16 f_u16_255_1(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u16)gIn[i] + h * (u16)255;
    return h;
    }
u16 f_u16_255_2(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u16)gIn[i] * (u16)255;
    return h;
    }
u16 f_u16_257_0(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u16)257 + (u16)gIn[i];
    return h;
    }
u16 f_u16_257_1(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u16)gIn[i] + h * (u16)257;
    return h;
    }
u16 f_u16_257_2(void)
    {
    u16 h = (u16)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u16)gIn[i] * (u16)257;
    return h;
    }
u32 f_u32_3_0(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u32)3 + (u32)gIn[i];
    return h;
    }
u32 f_u32_3_1(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u32)gIn[i] + h * (u32)3;
    return h;
    }
u32 f_u32_3_2(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u32)gIn[i] * (u32)3;
    return h;
    }
u32 f_u32_5_0(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u32)5 + (u32)gIn[i];
    return h;
    }
u32 f_u32_5_1(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u32)gIn[i] + h * (u32)5;
    return h;
    }
u32 f_u32_5_2(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u32)gIn[i] * (u32)5;
    return h;
    }
u32 f_u32_31_0(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u32)31 + (u32)gIn[i];
    return h;
    }
u32 f_u32_31_1(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u32)gIn[i] + h * (u32)31;
    return h;
    }
u32 f_u32_31_2(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u32)gIn[i] * (u32)31;
    return h;
    }
u32 f_u32_33_0(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u32)33 + (u32)gIn[i];
    return h;
    }
u32 f_u32_33_1(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u32)gIn[i] + h * (u32)33;
    return h;
    }
u32 f_u32_33_2(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u32)gIn[i] * (u32)33;
    return h;
    }
u32 f_u32_127_0(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u32)127 + (u32)gIn[i];
    return h;
    }
u32 f_u32_127_1(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u32)gIn[i] + h * (u32)127;
    return h;
    }
u32 f_u32_127_2(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u32)gIn[i] * (u32)127;
    return h;
    }
u32 f_u32_129_0(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u32)129 + (u32)gIn[i];
    return h;
    }
u32 f_u32_129_1(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u32)gIn[i] + h * (u32)129;
    return h;
    }
u32 f_u32_129_2(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u32)gIn[i] * (u32)129;
    return h;
    }
u32 f_u32_255_0(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u32)255 + (u32)gIn[i];
    return h;
    }
u32 f_u32_255_1(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u32)gIn[i] + h * (u32)255;
    return h;
    }
u32 f_u32_255_2(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u32)gIn[i] * (u32)255;
    return h;
    }
u32 f_u32_257_0(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u32)257 + (u32)gIn[i];
    return h;
    }
u32 f_u32_257_1(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u32)gIn[i] + h * (u32)257;
    return h;
    }
u32 f_u32_257_2(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u32)gIn[i] * (u32)257;
    return h;
    }
u32 f_u32_2147483647_0(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u32)2147483647 + (u32)gIn[i];
    return h;
    }
u32 f_u32_2147483647_1(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u32)gIn[i] + h * (u32)2147483647;
    return h;
    }
u32 f_u32_2147483647_2(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u32)gIn[i] * (u32)2147483647;
    return h;
    }
u32 f_u32_2147483649_0(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u32)2147483649 + (u32)gIn[i];
    return h;
    }
u32 f_u32_2147483649_1(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u32)gIn[i] + h * (u32)2147483649;
    return h;
    }
u32 f_u32_2147483649_2(void)
    {
    u32 h = (u32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u32)gIn[i] * (u32)2147483649;
    return h;
    }
u64 f_u64_3_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)3 + (u64)gIn[i];
    return h;
    }
u64 f_u64_3_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)3;
    return h;
    }
u64 f_u64_3_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)3;
    return h;
    }
u64 f_u64_5_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)5 + (u64)gIn[i];
    return h;
    }
u64 f_u64_5_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)5;
    return h;
    }
u64 f_u64_5_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)5;
    return h;
    }
u64 f_u64_31_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)31 + (u64)gIn[i];
    return h;
    }
u64 f_u64_31_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)31;
    return h;
    }
u64 f_u64_31_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)31;
    return h;
    }
u64 f_u64_33_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)33 + (u64)gIn[i];
    return h;
    }
u64 f_u64_33_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)33;
    return h;
    }
u64 f_u64_33_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)33;
    return h;
    }
u64 f_u64_127_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)127 + (u64)gIn[i];
    return h;
    }
u64 f_u64_127_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)127;
    return h;
    }
u64 f_u64_127_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)127;
    return h;
    }
u64 f_u64_129_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)129 + (u64)gIn[i];
    return h;
    }
u64 f_u64_129_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)129;
    return h;
    }
u64 f_u64_129_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)129;
    return h;
    }
u64 f_u64_255_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)255 + (u64)gIn[i];
    return h;
    }
u64 f_u64_255_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)255;
    return h;
    }
u64 f_u64_255_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)255;
    return h;
    }
u64 f_u64_257_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)257 + (u64)gIn[i];
    return h;
    }
u64 f_u64_257_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)257;
    return h;
    }
u64 f_u64_257_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)257;
    return h;
    }
u64 f_u64_2147483647_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)2147483647 + (u64)gIn[i];
    return h;
    }
u64 f_u64_2147483647_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)2147483647;
    return h;
    }
u64 f_u64_2147483647_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)2147483647;
    return h;
    }
u64 f_u64_2147483649_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)2147483649 + (u64)gIn[i];
    return h;
    }
u64 f_u64_2147483649_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)2147483649;
    return h;
    }
u64 f_u64_2147483649_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)2147483649;
    return h;
    }
u64 f_u64_4611686018427387905_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)4611686018427387905 + (u64)gIn[i];
    return h;
    }
u64 f_u64_4611686018427387905_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)4611686018427387905;
    return h;
    }
u64 f_u64_4611686018427387905_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)4611686018427387905;
    return h;
    }
u64 f_u64_9223372036854775807_0(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (u64)9223372036854775807 + (u64)gIn[i];
    return h;
    }
u64 f_u64_9223372036854775807_1(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (u64)gIn[i] + h * (u64)9223372036854775807;
    return h;
    }
u64 f_u64_9223372036854775807_2(void)
    {
    u64 h = (u64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (u64)gIn[i] * (u64)9223372036854775807;
    return h;
    }
i32 f_i32_3_0(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i32)3 + (i32)gIn[i];
    return h;
    }
i32 f_i32_3_1(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i32)gIn[i] + h * (i32)3;
    return h;
    }
i32 f_i32_3_2(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i32)gIn[i] * (i32)3;
    return h;
    }
i32 f_i32_5_0(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i32)5 + (i32)gIn[i];
    return h;
    }
i32 f_i32_5_1(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i32)gIn[i] + h * (i32)5;
    return h;
    }
i32 f_i32_5_2(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i32)gIn[i] * (i32)5;
    return h;
    }
i32 f_i32_31_0(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i32)31 + (i32)gIn[i];
    return h;
    }
i32 f_i32_31_1(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i32)gIn[i] + h * (i32)31;
    return h;
    }
i32 f_i32_31_2(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i32)gIn[i] * (i32)31;
    return h;
    }
i32 f_i32_33_0(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i32)33 + (i32)gIn[i];
    return h;
    }
i32 f_i32_33_1(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i32)gIn[i] + h * (i32)33;
    return h;
    }
i32 f_i32_33_2(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i32)gIn[i] * (i32)33;
    return h;
    }
i32 f_i32_127_0(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i32)127 + (i32)gIn[i];
    return h;
    }
i32 f_i32_127_1(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i32)gIn[i] + h * (i32)127;
    return h;
    }
i32 f_i32_127_2(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i32)gIn[i] * (i32)127;
    return h;
    }
i32 f_i32_129_0(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i32)129 + (i32)gIn[i];
    return h;
    }
i32 f_i32_129_1(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i32)gIn[i] + h * (i32)129;
    return h;
    }
i32 f_i32_129_2(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i32)gIn[i] * (i32)129;
    return h;
    }
i32 f_i32_255_0(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i32)255 + (i32)gIn[i];
    return h;
    }
i32 f_i32_255_1(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i32)gIn[i] + h * (i32)255;
    return h;
    }
i32 f_i32_255_2(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i32)gIn[i] * (i32)255;
    return h;
    }
i32 f_i32_257_0(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i32)257 + (i32)gIn[i];
    return h;
    }
i32 f_i32_257_1(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i32)gIn[i] + h * (i32)257;
    return h;
    }
i32 f_i32_257_2(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i32)gIn[i] * (i32)257;
    return h;
    }
i32 f_i32_2147483647_0(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i32)2147483647 + (i32)gIn[i];
    return h;
    }
i32 f_i32_2147483647_1(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i32)gIn[i] + h * (i32)2147483647;
    return h;
    }
i32 f_i32_2147483647_2(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i32)gIn[i] * (i32)2147483647;
    return h;
    }
i32 f_i32_2147483649_0(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i32)(u32)2147483649 + (i32)gIn[i];
    return h;
    }
i32 f_i32_2147483649_1(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i32)gIn[i] + h * (i32)(u32)2147483649;
    return h;
    }
i32 f_i32_2147483649_2(void)
    {
    i32 h = (i32)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i32)gIn[i] * (i32)(u32)2147483649;
    return h;
    }
i64 f_i64_3_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)3 + (i64)gIn[i];
    return h;
    }
i64 f_i64_3_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)3;
    return h;
    }
i64 f_i64_3_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)3;
    return h;
    }
i64 f_i64_5_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)5 + (i64)gIn[i];
    return h;
    }
i64 f_i64_5_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)5;
    return h;
    }
i64 f_i64_5_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)5;
    return h;
    }
i64 f_i64_31_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)31 + (i64)gIn[i];
    return h;
    }
i64 f_i64_31_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)31;
    return h;
    }
i64 f_i64_31_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)31;
    return h;
    }
i64 f_i64_33_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)33 + (i64)gIn[i];
    return h;
    }
i64 f_i64_33_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)33;
    return h;
    }
i64 f_i64_33_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)33;
    return h;
    }
i64 f_i64_127_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)127 + (i64)gIn[i];
    return h;
    }
i64 f_i64_127_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)127;
    return h;
    }
i64 f_i64_127_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)127;
    return h;
    }
i64 f_i64_129_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)129 + (i64)gIn[i];
    return h;
    }
i64 f_i64_129_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)129;
    return h;
    }
i64 f_i64_129_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)129;
    return h;
    }
i64 f_i64_255_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)255 + (i64)gIn[i];
    return h;
    }
i64 f_i64_255_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)255;
    return h;
    }
i64 f_i64_255_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)255;
    return h;
    }
i64 f_i64_257_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)257 + (i64)gIn[i];
    return h;
    }
i64 f_i64_257_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)257;
    return h;
    }
i64 f_i64_257_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)257;
    return h;
    }
i64 f_i64_2147483647_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)2147483647 + (i64)gIn[i];
    return h;
    }
i64 f_i64_2147483647_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)2147483647;
    return h;
    }
i64 f_i64_2147483647_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)2147483647;
    return h;
    }
i64 f_i64_2147483649_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)2147483649 + (i64)gIn[i];
    return h;
    }
i64 f_i64_2147483649_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)2147483649;
    return h;
    }
i64 f_i64_2147483649_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)2147483649;
    return h;
    }
i64 f_i64_4611686018427387905_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)4611686018427387905 + (i64)gIn[i];
    return h;
    }
i64 f_i64_4611686018427387905_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)4611686018427387905;
    return h;
    }
i64 f_i64_4611686018427387905_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)4611686018427387905;
    return h;
    }
i64 f_i64_9223372036854775807_0(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h * (i64)9223372036854775807 + (i64)gIn[i];
    return h;
    }
i64 f_i64_9223372036854775807_1(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = (i64)gIn[i] + h * (i64)9223372036854775807;
    return h;
    }
i64 f_i64_9223372036854775807_2(void)
    {
    i64 h = (i64)11;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        h = h + (i64)gIn[i] * (i64)9223372036854775807;
    return h;
    }
i32 main(void)
    {
    u64 s = (u64)0x9E3779B97F4A7C15;
    for (u32 i = (u32)0; i < (u32)61; i = i + (u32)1) : serial
        {
        s = s ^ (s << (u64)13);
        s = s ^ (s >> (u64)7);
        s = s ^ (s << (u64)17);
        gIn[i] = s;
        }
    u64 mix = (u64)0;
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_3_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_3_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_3_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_5_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_5_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_5_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_31_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_31_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_31_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_33_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_33_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_33_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_127_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_127_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_127_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_129_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_129_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u8_129_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_3_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_3_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_3_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_5_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_5_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_5_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_31_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_31_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_31_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_33_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_33_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_33_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_127_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_127_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_127_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_129_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_129_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_129_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_255_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_255_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_255_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_257_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_257_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u16_257_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_3_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_3_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_3_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_5_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_5_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_5_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_31_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_31_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_31_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_33_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_33_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_33_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_127_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_127_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_127_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_129_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_129_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_129_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_255_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_255_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_255_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_257_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_257_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_257_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_2147483647_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_2147483647_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_2147483647_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_2147483649_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_2147483649_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u32_2147483649_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_3_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_3_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_3_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_5_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_5_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_5_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_31_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_31_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_31_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_33_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_33_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_33_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_127_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_127_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_127_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_129_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_129_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_129_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_255_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_255_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_255_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_257_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_257_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_257_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_2147483647_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_2147483647_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_2147483647_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_2147483649_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_2147483649_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_2147483649_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_4611686018427387905_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_4611686018427387905_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_4611686018427387905_2();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_9223372036854775807_0();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_9223372036854775807_1();
    mix = mix * (u64)1099511628211 ^ (u64)f_u64_9223372036854775807_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_3_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_3_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_3_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_5_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_5_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_5_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_31_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_31_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_31_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_33_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_33_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_33_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_127_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_127_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_127_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_129_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_129_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_129_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_255_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_255_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_255_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_257_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_257_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_257_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_2147483647_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_2147483647_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_2147483647_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_2147483649_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_2147483649_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u32)f_i32_2147483649_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_3_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_3_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_3_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_5_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_5_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_5_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_31_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_31_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_31_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_33_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_33_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_33_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_127_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_127_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_127_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_129_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_129_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_129_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_255_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_255_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_255_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_257_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_257_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_257_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_2147483647_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_2147483647_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_2147483647_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_2147483649_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_2147483649_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_2147483649_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_4611686018427387905_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_4611686018427387905_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_4611686018427387905_2();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_9223372036854775807_0();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_9223372036854775807_1();
    mix = mix * (u64)1099511628211 ^ (u64)(u64)f_i64_9223372036854775807_2();
    Stdio.printf("f_u8_3_0 %llx\n", (u64)f_u8_3_0());
    Stdio.printf("f_u8_33_0 %llx\n", (u64)f_u8_33_0());
    Stdio.printf("f_u16_3_0 %llx\n", (u64)f_u16_3_0());
    Stdio.printf("f_u16_33_0 %llx\n", (u64)f_u16_33_0());
    Stdio.printf("f_u16_255_0 %llx\n", (u64)f_u16_255_0());
    Stdio.printf("f_u32_5_0 %llx\n", (u64)f_u32_5_0());
    Stdio.printf("f_u32_127_0 %llx\n", (u64)f_u32_127_0());
    Stdio.printf("f_u32_257_0 %llx\n", (u64)f_u32_257_0());
    Stdio.printf("f_u64_3_0 %llx\n", (u64)f_u64_3_0());
    Stdio.printf("f_u64_33_0 %llx\n", (u64)f_u64_33_0());
    Stdio.printf("f_u64_255_0 %llx\n", (u64)f_u64_255_0());
    Stdio.printf("f_u64_2147483649_0 %llx\n", (u64)f_u64_2147483649_0());
    Stdio.printf("f_i32_3_0 %llx\n", (u64)(u32)f_i32_3_0());
    Stdio.printf("f_i32_33_0 %llx\n", (u64)(u32)f_i32_33_0());
    Stdio.printf("f_i32_255_0 %llx\n", (u64)(u32)f_i32_255_0());
    Stdio.printf("f_i32_2147483649_0 %llx\n", (u64)(u32)f_i32_2147483649_0());
    Stdio.printf("f_i64_31_0 %llx\n", (u64)(u64)f_i64_31_0());
    Stdio.printf("f_i64_129_0 %llx\n", (u64)(u64)f_i64_129_0());
    Stdio.printf("f_i64_2147483647_0 %llx\n", (u64)(u64)f_i64_2147483647_0());
    Stdio.printf("f_i64_9223372036854775807_0 %llx\n", (u64)(u64)f_i64_9223372036854775807_0());
    Stdio.printf("%u loops, mix %llx\n", (u32)174, mix);
    return 0;
    }
