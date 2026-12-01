// The most negative value divided by -1 wraps inside par blocks too (owner
// ruling 2026-12-01): the quotient is the dividend and the remainder 0, on
// every device, at both goals, for 32- and 64-bit and narrow types. Each
// block's results are checked against the rule itself.
//xtc-na: xt6502, m68k — par has no threads there
#import "Stdio.xc"
#import "Par.xc"
#define N 64
i32 a32[N]; i32 b32[N]; i32 q32[N]; i32 r32[N];
i64 a64[N]; i64 b64[N]; i64 q64[N]; i64 r64[N];
i16 a16[N]; i16 b16[N]; i16 q16[N]; i16 r16[N];
i32 qs32[N]; i32 rs32[N];
u32 bad = 0;

void fail(u8* what, u32 i)
{
    if (bad < 8) Stdio.printf("BAD %s at %d\n", what, (i32)i);
    bad = bad + 1;
}

// What a / b and a % b must be: a divisor of -1 negates (wrapping) and
// leaves no remainder; others are the usual truncating division.
i32 wantQ32(i32 a, i32 b) { if (b == -1) return (i32)((u32)0 - (u32)a); return a / b; }
i32 wantR32(i32 a, i32 b) { if (b == -1) return 0; return a % b; }
i64 wantQ64(i64 a, i64 b) { if (b == -1) return (i64)((u64)0 - (u64)a); return a / b; }
i64 wantR64(i64 a, i64 b) { if (b == -1) return 0; return a % b; }

void check()
{
    for (u32 i = 0; i < N; i++) : serial
    {
        if (q32[i] != wantQ32(a32[i], b32[i])) fail("i32 /", i);
        if (r32[i] != wantR32(a32[i], b32[i])) fail("i32 %", i);
        if (qs32[i] != wantQ32(a32[i], b32[i])) fail("i32 / speed", i);
        if (rs32[i] != wantR32(a32[i], b32[i])) fail("i32 % speed", i);
        if (q64[i] != wantQ64(a64[i], b64[i])) fail("i64 /", i);
        if (r64[i] != wantR64(a64[i], b64[i])) fail("i64 %", i);
        if ((i32)q16[i] != (i32)(i16)((i32)a16[i] / (i32)b16[i])) fail("i16 /", i);
        if ((i32)r16[i] != (i32)a16[i] % (i32)b16[i]) fail("i16 %", i);
    }
}

i32 main(void)
{
    i32 m32 = (i32)-2147483647 - (i32)1;
    i64 m64 = (i64)-9223372036854775807 - (i64)1;
    for (u32 i = 0; i < N; i++) : serial
    {
        // Every fourth item is the overflow; the rest vary sign and size.
        u32 k = i % (u32)4;
        a32[i] = k == 0 ? m32 : (i32)(i * (u32)977) - (i32)20000;
        b32[i] = k == 0 || k == 3 ? (i32)-1 : (i32)(i % (u32)7) + (i32)2 - (i32)(k * (u32)5);
        if (b32[i] == 0) b32[i] = 3;
        a64[i] = k == 0 ? m64 : (i64)a32[i] * (i64)100003;
        b64[i] = (i64)b32[i];
        a16[i] = k == 0 ? (i16)-32768 : (i16)a32[i];
        b16[i] = (i16)b32[i];
    }
    par sdiv32 :device(gpu) :goal(accuracy) { for (u32 i in 0..N) { q32[i] = a32[i] / b32[i]; r32[i] = a32[i] % b32[i]; } }
    par sdivs :device(gpu) :goal(speed) { for (u32 i in 0..N) { qs32[i] = a32[i] / b32[i]; rs32[i] = a32[i] % b32[i]; } }
    par sdiv64 :device(gpu) { for (u32 i in 0..N) { q64[i] = a64[i] / b64[i]; r64[i] = a64[i] % b64[i]; } }
    par sdiv16 :device(gpu) { for (u32 i in 0..N) { q16[i] = a16[i] / b16[i]; r16[i] = a16[i] % b16[i]; } }
    check();
    // The same blocks on the CPU.
    for (u32 i = 0; i < N; i++) : serial { q32[i] = 0; r32[i] = 0; qs32[i] = 0; rs32[i] = 0; q64[i] = 0; r64[i] = 0; q16[i] = 0; r16[i] = 0; }
    par cdiv32 :device(cpu) { for (u32 i in 0..N) { q32[i] = a32[i] / b32[i]; r32[i] = a32[i] % b32[i]; qs32[i] = a32[i] / b32[i]; rs32[i] = a32[i] % b32[i]; } }
    par cdiv64 :device(cpu) { for (u32 i in 0..N) { q64[i] = a64[i] / b64[i]; r64[i] = a64[i] % b64[i]; } }
    par cdiv16 :device(cpu) { for (u32 i in 0..N) { q16[i] = a16[i] / b16[i]; r16[i] = a16[i] % b16[i]; } }
    check();
    if (bad == 0)
        Stdio.printf("par signed division overflow wraps\n");
    return 0;
}
