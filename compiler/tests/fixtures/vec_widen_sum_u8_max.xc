//xtc-flags: --par-style=cpu
// vec_widen_sum_u8_max.xc — a u8 array summed into a u32 widens twice: bytes
// in pairs into u16 lanes, those in pairs into u32 lanes. A u16 lane made
// from two bytes is at most 510, which the second step may add with a signed
// multiply; these sums hold it at its bound (every byte 0xFF) and every byte
// at 0x80 or more, over the whole vector body, a remainder, and a start that
// is not a multiple of the vector.
#import "Stdio.xc"

u32 bsum(u8* p, u64 n)
{
    u32 s = 0;
    for (u64 i = 0; i < n; i++)
        s = s + p[i];
    return s;
}

void main(void)
{
    u8* b = new u8[4096];
    for (u64 i = 0; i < 4096; i++)
        b[i] = $ff;
    Stdio.printf("%u %u %u\n", bsum(b, 4096), bsum(b + 3, 61), bsum(b + 1, 4095));
    for (u64 i = 0; i < 4096; i++)
        b[i] = (u8)($80 | (i * 40503));
    Stdio.printf("%u %u %u\n", bsum(b, 4096), bsum(b + 5, 37), bsum(b + 1, 4095));
}
