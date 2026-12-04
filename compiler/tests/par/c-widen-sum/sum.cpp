// Byte and halfword sums into a 32-bit int, as string scanning does
// (#1000). clang's IR widens each element with `zext` and sums in i32;
// xcc's x86-64 build gives each of these functions AVX2 and AVX-512 copies.
#include <cstdio>
#include <cstdint>
#include <cstddef>
static uint8_t buf[1 << 16];
static uint16_t half[1 << 12];
__attribute__((noinline)) static unsigned bsum(const uint8_t *p, size_t n)
{
    unsigned s = 0;
    for (size_t i = 0; i < n; i++)
        s += p[i];
    return s;
}
__attribute__((noinline)) static int csum(const char *p, size_t n)
{
    int s = 0;
    for (size_t i = 0; i < n; i++)
        s += (unsigned char)p[i];
    return s;
}
__attribute__((noinline)) static unsigned hsum(const uint16_t *p, size_t n)
{
    unsigned s = 0;
    for (size_t i = 0; i < n; i++)
        s += p[i];
    return s;
}
int main(int argc, char **)
{
    for (size_t i = 0; i < sizeof buf; i++)
        buf[i] = (uint8_t)((i * 2654435761u) >> 13) + (uint8_t)argc;
    for (size_t i = 0; i < sizeof half / sizeof half[0]; i++)
        half[i] = (uint16_t)((i * 40503u) ^ 0xa5a5u);
    unsigned w = 0;
    for (int r = 0; r < 300; r++)
        w += bsum(buf + (r & 7), sizeof buf - 8);
    printf("%u %u %d\n", bsum(buf, sizeof buf), w, csum((const char *)buf + 3, sizeof buf - 7));
    printf("%u %d %u\n", bsum(buf + 1, 13), csum((const char *)buf, 0), hsum(half, sizeof half / sizeof half[0]));
    printf("%u\n", hsum(half + 5, 37));
    return 0;
}
