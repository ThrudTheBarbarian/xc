// vec_ordered_int.xc — an integer sum vectorised just before a float divide.
// The vectoriser's test for an ordered float sum (its lanes added one by one,
// in order) looked at the loop's exit block too, found the divide there and
// took this integer sum for one: its lanes were added with FAdd on integer
// registers, and the assembler refused "fadd w2, w2, w3". Found by the fuzzer.

#import "Stdio.xc"

u32 g0;
u32 ga0[16];
f64 fv1 = 30.5;
f64 fv2 = 2.25;

void main(void)
{
    for (u32 i in 0..16) ga0[i] = i * (u32)2654435761 + (u32)7;
    i16 nt7 = (i16)((((u16)((i32)-2015958558)) % (u16)8) + (u16)1);
    i16 nt9 = (i16)((((u16)31584) % (u16)16) + (u16)13);
    u32 v10 = (u32)3745668456;
    for (i16 lc8 = (i16)0; lc8 < nt9; lc8 = lc8 + (i16)1) { v10 = (u32)(v10 + ga0[lc8]); }
    g0 = (u32)((u32)(((f64)((((bf16)(fv2) + (bf16)(fv1)) - ((bf16)((i32)((((i8)nt7 ^ (i8)30) < (i8)-117))) / (bf16)(fv2)))))));
    Stdio.printf("%lu %lu\n", v10, g0);
}
