// trunc_then_widen.xc — a 64-bit value truncated to 32 bits, then widened.
//
// `i64 - (u32)x`: the u32 is the low word of x, then zero-extended for the
// 64-bit subtraction. On arm64 the truncation is a 32-bit move and the zero
// extension trusts it, so a truncation written onto its own register as
// nothing left x's high word there, and the subtraction took the whole of x
// (at -O0 the high half of the result was garbage). Found by the fuzzer;
// tests/driver/trunc-widen-o0.sh runs it at -O0 too.
#import "Stdio.xc"

i64 g0;
u64 gw = (u64)11134036446098404713;

u64 viaU32(u64 w) { return (u64)((i64)0 - (u32)w); }

i32 main(void)
{
    u64 r = (u64)((g0 / (i64)7) - (u32)(g0 | (u64)11134036446098404713));
    Stdio.printf("%lu %lu\n", (u32)(r >> (u64)32), (u32)r);
    i64 a = g0 / (i64)7;
    u32 b = (u32)(g0 | gw);
    u64 r2 = (u64)(a - b);
    Stdio.printf("%lu %lu\n", (u32)(r2 >> (u64)32), (u32)r2);
    u64 r3 = viaU32(gw);
    Stdio.printf("%lu %lu\n", (u32)(r3 >> (u64)32), (u32)r3);
    u64 back = (u64)(u32)gw;
    Stdio.printf("%lu %lu\n", (u32)(back >> (u64)32), (u32)back);
    return 0;
}
