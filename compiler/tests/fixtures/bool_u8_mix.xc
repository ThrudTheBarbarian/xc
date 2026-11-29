// bool_u8_mix.xc — a comparison cast to u8, used as a u8.
//
// `(u8)(a > b)` is a u8 holding 0 or 1; a cast to u8 of a value the AST calls
// bool is no instruction, so the IR value stays a Bool. Used in arithmetic
// beside a u8 (`+`, `&`, `|`) and as one arm of a ternary whose other arm is
// a u8, it meets a U8 there. The reference's verifier refused the first, and
// both compilers refused the second ("branches produce different types (U8
// and Bool)"). Found by the fuzzer.
#import "Stdio.xc"

u8 addCmp(u8 a, u16 b) { return (u8)((a & (u8)194) + (u8)(b > (u16)3)); }
u8 andCmp(u8 a, u8 b) { return (u8)(a & (u8)(a > b)); }
u8 orCmp(u8 a, u8 b) { return (u8)((u8)(a == b) | (u8)(a & (u8)6)); }
u8 pick(u8 a, u8 b, bool c) { return (u8)(c ? (u8)a : (u8)(a > b)); }
u8 pick2(u8 a, u8 b, bool c) { return (u8)(c ? (u8)(a < b) : (u8)b); }

i32 main(void)
{
    Stdio.printf("%d %d\n", (i32)addCmp((u8)200, (u16)9), (i32)addCmp((u8)200, (u16)2));
    Stdio.printf("%d %d\n", (i32)andCmp((u8)9, (u8)3), (i32)andCmp((u8)3, (u8)9));
    Stdio.printf("%d %d\n", (i32)orCmp((u8)5, (u8)5), (i32)orCmp((u8)5, (u8)7));
    Stdio.printf("%d %d %d %d\n", (i32)pick((u8)9, (u8)3, true), (i32)pick((u8)9, (u8)3, false),
                 (i32)pick((u8)2, (u8)3, false), (i32)pick2((u8)2, (u8)3, true));
    Stdio.printf("%d\n", (i32)pick2((u8)4, (u8)3, false));
    return 0;
}
