// The GPU opened in the background from main's start (#230): some work comes
// before the first block, then a block runs twice. The integer sum is the
// same on every device. With an argument, the bits of a :goal(speed) result
// are printed too, for tests/par/warmup.sh, which checks that they are the
// same from run to run (the block waits for the device by default).
//xtc-na: xt6502, m68k — par has no threads there
#import "Stdio.xc"
#import "Par.xc"
#define N 262144
f32 a[N];
f32 b[N];
u32 c[N];
void step(f32 k)
{
    par scale :goal(speed) { for (u32 i in 0..N) { b[i] = a[i] * k + 1.0; c[i] = (u32)i * 3 + 1; } }
}
i32 main(i32 argc, u8** argv)
{
    u64 h = 1469598103934665603;
    for (u32 r = 0; r < 8; r++) : serial
        for (u32 i = 0; i < N; i++) : serial
            h = (h ^ (u64)i) * 1099511628211;
    for (u32 i = 0; i < N; i++) : serial
        a[i] = (f32)(i % 97) * 0.37;
    step(2.0);
    step(3.0);
    u64 s = 0;
    for (u32 i = 0; i < N; i++) : serial
        s = s + (u64)c[i];
    Stdio.printf("sum %llu h %llu\n", s, h);
    if (argc > 1)
        {
        u32 bits = 0;
        for (u32 i = 0; i < N; i++) : serial
            bits = bits * 31 + *(u32*)&b[i];
        Stdio.printf("bits %u\n", bits);
        }
    return 0;
}
