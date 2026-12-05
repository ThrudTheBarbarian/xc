//xtc-flags: --par-style=cpu
// A count of the narrow elements that pass a compare, as a sum of the
// compare: `n += (u32)(a[i] == k)` over u8, i8, u16 and i16 arrays into a
// 32-bit count (#1000). The vectoriser compares a vector of elements at
// their own width, keeps a 1 in each lane that passed, and widens those up
// to the 32-bit lanes it sums, as a widening sum does. Runtime trips that
// are not whole vectors, a constant bound, signed and unsigned predicates,
// and a bound passed in.
#import "Stdio.xc"

#define N 4096

u32 eqCount(u8* a, u64 n) { u32 c = 0; for (u64 i = 0; i < n; i++) : serial c += (u32)(a[i] == 44); return c; }
u32 gtCount(u8* a, u64 n) { u32 c = 0; for (u64 i = 0; i < n; i++) : serial c += (u32)(a[i] > 200); return c; }
i32 ltCount(i8* a, u64 n, i8 lo) { i32 c = 0; for (u64 i = 0; i < n; i++) : serial c += (i32)(a[i] < lo); return c; }
u32 hCount(u16* a, u64 n) { u32 c = 0; for (u64 i = 0; i < n; i++) : serial c += (u32)(a[i] >= 40000); return c; }
u32 sCount(i16* a, u64 n) { u32 c = 0; for (u64 i = 0; i < n; i++) : serial c += (u32)(-300 > a[i]); return c; }
u32 fixedCount(u8* a) { u32 c = 0; for (u32 i = 0; i < N; i++) : serial c += (u32)(a[i] != 7); return c; }

i32 main(void)
{
    u8* b = new u8[N + 16];
    u16* h = new u16[N + 16];
    for (u32 i = 0; i < N + 16; i++) : serial
        {
        b[i] = (u8)((i * 40503) >> 5);
        h[i] = (u16)((i * 40503) ^ $a5a5);
        }
    Stdio.printf("%u %u %u\n", eqCount(b, N), eqCount(b + 3, 4093), eqCount(b + 1, 15));
    Stdio.printf("%u %u\n", gtCount(b, N), gtCount(b + 5, 61));
    Stdio.printf("%d %d\n", ltCount((i8*)b, N, (i8)-100), ltCount((i8*)b + 2, 1000, (i8)3));
    Stdio.printf("%u %u\n", hCount(h, N), hCount(h + 1, 4001));
    Stdio.printf("%u %u\n", sCount((i16*)h, N), sCount((i16*)h + 7, 33));
    Stdio.printf("%u\n", fixedCount(b + 9));
    return 0;
}
