//xtc-flags: --par-style=cpu
// vec_widen_sum_u16.xc — a u16 array summed into a u32 is a widening sum:
// lanes added in pairs into u32 lanes. Every u16 is unsigned, including
// those of 0x8000 and more (on x86-64 these were added as negative).
// The sums cover the whole vector body, a remainder, and a start that is
// not a multiple of the vector.
#import "Stdio.xc"

u32 hsum(u16* p, u64 n)
{
    u32 s = 0;
    for (u64 i = 0; i < n; i++)
        s = s + p[i];
    return s;
}

u32 bsum(u8* p, u64 n)
{
    u32 s = 0;
    for (u64 i = 0; i < n; i++)
        s = s + p[i];
    return s;
}

void main(void)
{
    u16* h = new u16[4096];
    u8* b = new u8[4096];
    for (u64 i = 0; i < 4096; i++)
    {
        h[i] = (u16)((i * 40503) ^ $a5a5);
        b[i] = (u8)((i * 40503) >> 5);
    }
    Stdio.printf("%u %u %u\n", hsum(h, 4096), hsum(h + 5, 37), hsum(h + 1, 4095));
    for (u64 i = 0; i < 4096; i++)
        h[i] = $ffff;
    Stdio.printf("%u %u\n", hsum(h, 4096), hsum(h + 3, 61));
    Stdio.printf("%u %u\n", bsum(b, 4096), bsum(b + 7, 100));
}
