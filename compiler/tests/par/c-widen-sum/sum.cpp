// Byte and halfword sums into a 32-bit int, and counts of the bytes or
// halfwords that pass a test, as string scanning does (#1000), and a loop
// that does both with one load. clang's IR
// widens each element, or each compare, with `zext` and sums in i32; xcc's
// x86-64 build gives each of these functions AVX2 and AVX-512 copies.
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
__attribute__((noinline)) static unsigned ccount(const char *p, size_t n)
{
    unsigned c = 0;
    for (size_t i = 0; i < n; i++)
        c += p[i] == ',';
    return c;
}
__attribute__((noinline)) static int ucount(const uint8_t *p, size_t n)
{
    int c = 0;
    for (size_t i = 0; i < n; i++)
        c = p[i] > 200 ? c + 1 : c;
    return c;
}
__attribute__((noinline)) static unsigned scount(const signed char *p, size_t n, signed char lo)
{
    unsigned c = 0;
    for (size_t i = 0; i < n; i++)
        if (p[i] < lo)
            c++;
    return c;
}
__attribute__((noinline)) static unsigned hcount(const int16_t *p, size_t n)
{
    unsigned c = 0;
    for (size_t i = 0; i < n; i++)
        c += p[i] >= -1000;
    return c;
}
// string_scan's loop: one load read by a compare and by a sum. Both reduce
// as lanes; the byte reads unsigned for both.
__attribute__((noinline)) static unsigned scan(const uint8_t *p, size_t n)
{
    unsigned c = 0, s = 0;
    for (size_t i = 0; i < n; i++)
        {
        if (p[i] == 44)
            c = c + 1;
        s = s + p[i];
        }
    return s + c * 65536u;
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
    const char *cs = (const char *)buf;
    unsigned k = 0;
    for (int r = 0; r < 300; r++)
        k += ccount(cs + (r & 7), sizeof buf - 8);
    printf("%u %u %u %d\n", ccount(cs, sizeof buf), k, ccount(cs + 1, 4095), ucount(buf + 2, sizeof buf - 5));
    printf("%u %u %u\n", scount((const signed char *)buf, sizeof buf, -100), scount((const signed char *)buf + 7, 61, (signed char)argc),
           hcount((const int16_t *)half, sizeof half / sizeof half[0]));
    printf("%u %d\n", hcount((const int16_t *)half + 3, 4001), ucount(buf, 15));
    printf("%u %u\n", scan(buf, sizeof buf), scan(buf + 3, 4093));
    return 0;
}
