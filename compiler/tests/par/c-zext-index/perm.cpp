// c-zext-index/perm.cpp: table lookups through an unsigned index that is
// used again after the lookup (perlin's perm[perm[x] + y], then + 1). clang
// zero-extends each index to 64 bits before the getelementptr. xcc reads
// functions with loops, so the lookups are in loops.
#include <cstdio>

static unsigned perm[512];
static unsigned out[256 * 64];

// One index, read twice: perm[a] and perm[a + 1].
__attribute__((noinline)) static void pairs(void)
{
    for (unsigned x = 0; x < 256; x++)
        for (unsigned y = 0; y < 64; y++)
            {
            unsigned a = perm[x & 255] + y;
            out[x * 64 + y] = perm[a] * 3 + perm[a + 1];
            }
}

// Many indices live at once, so some of them are kept in memory.
__attribute__((noinline)) static void many(void)
{
    for (unsigned x = 0; x < 256; x++)
        for (unsigned y = 0; y < 64; y++)
            {
            unsigned a = perm[x & 255] + y, b = perm[(x + 1) & 255] + y, c = perm[(x + 2) & 255] + y;
            unsigned d = perm[(x + 3) & 255] + y, e = perm[(x + 4) & 255] + y, f = perm[(x + 5) & 255] + y;
            unsigned g = perm[(x + 6) & 255] + y, h = perm[(x + 7) & 255] + y;
            unsigned s = perm[a] + perm[b] * 2 + perm[c] * 3 + perm[d] * 5 + perm[e] * 7 + perm[f] * 11
                         + perm[g] * 13 + perm[h] * 17;
            out[x * 64 + y] += s + perm[a + 1] + perm[b + 1] + perm[c + 1] + perm[d + 1] + perm[e + 1]
                               + perm[f + 1] + perm[g + 1] + perm[h + 1];
            }
}

int main()
{
    unsigned r = 12345;
    for (unsigned i = 0; i < 256; i++)
        {
        r = r * 1103515245u + 12345u;
        perm[i] = (r >> 16) & 255;
        }
    for (unsigned i = 0; i < 256; i++)
        perm[i + 256] = perm[i];
    pairs();
    many();
    unsigned s = 0;
    for (unsigned i = 0; i < 256 * 64; i++)
        s = s * 31 + out[i];
    std::printf("%u\n", s);
    return 0;
}
