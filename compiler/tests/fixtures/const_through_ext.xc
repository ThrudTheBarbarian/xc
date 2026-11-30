// const_through_ext.xc — a constant reached through casts, folded.
//
// The optimiser folds a constant operand into its instruction, looking through
// the casts between them. It applied the truncations and skipped the
// extensions, so `(i64)(u32)v` with v the i8 constant -103 folded to the
// 64-bit -103, not 4294967193, and an Or of it set the whole high word (both
// compilers, -O2 and above). Each cast is applied now, and the strength
// reduction's look at a multiplier does the same: `(u16)(u8)256` is 0, so a
// multiply by it is 0, not a shift by 8. Found by the fuzzer.
#import "Stdio.xc"

u16 gx = (u16)7;

i32 main(void)
{
    i8 v2 = (i8)-103;
    i64 p = (i64)((i64)-5265044234379535524 | (u32)v2);
    u64 z = (u64)((u32)v2);
    i64 s = (i64)((i32)v2);
    u16 m = (u16)(gx * (u16)(u8)(u16)256);
    u16 n = (u16)(gx * (u16)(u8)(u16)260);
    Stdio.printf("%lu %lu\n", (u32)(p >> (i64)32), (u32)p);
    Stdio.printf("%lu %lu\n", (u32)(z >> (u64)32), (u32)z);
    Stdio.printf("%lu %lu\n", (u32)(s >> (i64)32), (u32)s);
    Stdio.printf("%lu %lu\n", (u32)m, (u32)n);
    return 0;
}
