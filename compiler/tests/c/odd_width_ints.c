#include <stdio.h>
#include <stdint.h>
/* #1672: integers of odd widths in the C reader. Packed bitfield structs
   make clang load and store their bits as one integer of an odd width (an
   i3, i24, i40, i48 or i56); a read, a write and arithmetic on each field,
   signed and unsigned, and __int128 (an i128) beside them. A width the
   reader holds is read; one it does not (arithmetic at the odd width) leaves
   the function to clang, which must not crash the compile. Valid C and C++. */
#pragma pack(push)
#pragma pack(1)
struct W3  { unsigned a : 1; signed b : 2; };
struct W24 { signed a : 7; unsigned b : 9; signed c : 8; };
struct W40 { unsigned a : 13; signed b : 27; };
struct W48 { signed f0 : 13; signed f1 : 16; unsigned f2 : 19; };
struct W56 { signed a : 21; unsigned b : 17; signed c : 18; };
struct W64 { signed long long a : 64; };
#pragma pack(pop)

static volatile struct W3  g3  = { 1, -2 };
static volatile struct W24 g24 = { -60, 300, 100 };
static struct W40 g40 = { 8000, -60000000 };
static volatile struct W48 g48 = { 58, 110, 469 };
static struct W56 g56 = { -1000000, 70000, 131071 };

static int64_t mix(struct W56 *p, int k)
{
    p->a = p->a * 3 + k;
    p->b = p->b + (unsigned)k * 1000u;
    p->c = p->c - k;
    return (int64_t)p->a + p->b + p->c;
}

/* Values of such types through a loop and a branch: a phi of an i128, and
   of a bitfield unit when clang keeps it whole. */
static volatile int trips = 1000;
static __int128 sum_to(int n, __int128 step)
{
    __int128 acc = 0;
    for (int i = 0; i < trips && i < n; i++)
        {
        if (i & 1)
            acc = acc * 3 + step;
        else
            acc = acc - i;
        }
    return acc;
}
static int pick(int c, struct W48 *p, struct W48 *q)
{
    struct W48 r = c ? *p : *q;
    return r.f1 + (int)r.f2;
}

int main(void)
{
    struct W40 l40 = g40;
    struct W64 w64 = { -5 };
    __int128 big = (__int128)0x123456789abcdefLL * 0x10000LL;
    g3.b = g3.b + 1;
    g24.a = g24.a - 5; g24.b = g24.b ^ 0x1ff; g24.c = -g24.c;
    l40.b = l40.b >> 3; l40.a = l40.a << 2;
    g48.f1 = -7; g48.f2 = g48.f2 * 1000;
    printf("w3 %u %d\n", g3.a, g3.b);
    printf("w24 %d %u %d\n", g24.a, g24.b, g24.c);
    printf("w40 %u %d\n", l40.a, l40.b);
    printf("w48 %d %d %u\n", g48.f0, g48.f1, g48.f2);
    printf("w56 %lld %lld\n", (long long)mix(&g56, 7), (long long)mix(&g56, -3));
    printf("w64 %lld\n", (long long)(w64.a * 7));
    printf("i128 %llx %llx\n", (unsigned long long)(big >> 64), (unsigned long long)big);
    __int128 t = sum_to(1000, big);
    struct W48 a = { 1, 2, 3 }, b = { 4, -5, 6 };
    printf("loop %llx %llx\n", (unsigned long long)(t >> 64), (unsigned long long)t);
    printf("pick %d %d\n", pick(1, &a, &b), pick(0, &a, &b));
    return 0;
}
