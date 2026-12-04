//xtc-flags: --par-style=cpu
// A count against a u32 constant with its top bit set: the splat's scalar is
// the unsigned value (3000000000), so the lane compare is unsigned and x86-64
// loads the constant as it is written. Counts above, at and below 2^31, and
// an equality with the top bit set.
#import "Stdio.xc"

#define N 4096

u32 geTop(u32* a) { u32 n = 0; for (u32 i = 0; i < N; i++) : serial if (a[i] >= 3000000000) n++; return n; }
u32 ltTop(u32* a) { u32 n = 0; for (u32 i = 0; i < N; i++) : serial if (a[i] < 2147483648) n++; return n; }
u32 gtMax(u32* a) { u32 n = 0; for (u32 i = 0; i < N; i++) : serial if (a[i] > 4294967290) n++; return n; }
u32 eqTop(u32* a) { u32 n = 0; for (u32 i = 0; i < N; i++) : serial if (a[i] == 4294967295) n++; return n; }

i32 main(void)
{
    u32* u = new u32[N];
    for (u32 i = 0; i < N; i++) : serial
        u[i] = i * 2654435761;
    u[7] = 4294967295;
    u[100] = 4294967293;
    Stdio.printf("%u %u %u %u\n", geTop(u), ltTop(u), gtMax(u), eqTop(u));
    return 0;
}
