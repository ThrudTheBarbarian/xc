//xtc-flags: -msimd=base --par-style=cpu
// Vector compares whose x86-64 SSE2 form swaps its operands (a < b is
// b > a): the result may be given the register the loaded vector is in, so
// that vector has to be read before the other side is copied over it. These
// counted 0 in the SSE2 code. Signed and unsigned, bytes, halfwords and
// words, the inverted forms (>=, <=) too.
#import "Stdio.xc"

#define N 4096

u32 ltU8(u8* a, u8 k) { u32 n = 0; for (u32 i = 0; i < N; i++) : serial if (a[i] < k) n++; return n; }
u32 geU8(u8* a) { u32 n = 0; for (u32 i = 0; i < N; i++) : serial if (a[i] >= 200) n++; return n; }
u32 leU8(u8* a) { u32 n = 0; for (u32 i = 0; i < N; i++) : serial if (a[i] <= 17) n++; return n; }
u32 ltI32(i32* a) { u32 n = 0; for (u32 i = 0; i < N; i++) : serial if (a[i] < -5) n++; return n; }
u32 geI32(i32* a) { u32 n = 0; for (u32 i = 0; i < N; i++) : serial if (a[i] >= 40) n++; return n; }
u32 ltU16(u16* a) { u32 n = 0; for (u32 i = 0; i < N; i++) : serial if (a[i] < 30000) n++; return n; }
u32 geU32(u32* a) { u32 n = 0; for (u32 i = 0; i < N; i++) : serial if (a[i] >= 2000000000) n++; return n; }

i32 main(void)
{
    u8* b = new u8[N];
    i32* w = new i32[N];
    u16* h = new u16[N];
    u32* u = new u32[N];
    for (u32 i = 0; i < N; i++) : serial
        {
        b[i] = (u8)((i * 40503) >> 5);
        w[i] = (i32)b[i] - 128;
        h[i] = (u16)((i * 40503) ^ $a5a5);
        u[i] = i * 2654435761;
        }
    Stdio.printf("%u %u %u\n", ltU8(b, 100), geU8(b), leU8(b));
    Stdio.printf("%u %u\n", ltI32(w), geI32(w));
    Stdio.printf("%u %u\n", ltU16(h), geU32(u));
    return 0;
}
