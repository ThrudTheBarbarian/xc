#include <stdio.h>
/* #2062: a store to an integer whose store size is not 1, 2, 4 or 8 bytes
   (clang's i17-i24 and i33-i56, from packed bitfields) writes exactly that
   many bytes, and a load reads only them. Each struct sits between guard
   bytes that must come through unchanged; a volatile field too. Each field
   is unsigned and fills its unit, so xcc reads these functions itself (a
   sign extension, or a field narrower than its unit, leaves the function
   to clang). */
#pragma pack(push)
#pragma pack(1)
struct B3 { unsigned char lo[2]; unsigned f : 24; unsigned char hi[2]; };
struct B5 { unsigned char lo[2]; unsigned long long f : 40; unsigned char hi[2]; };
struct B6 { unsigned char lo[2]; unsigned long long f : 48; unsigned char hi[2]; };
struct B7 { unsigned char lo[2]; unsigned long long f : 56; unsigned char hi[2]; };
#pragma pack(pop)

static struct B3 b3 = { { 0xA1, 0xA2 }, 1, { 0xA3, 0xA4 } };
static struct B5 b5 = { { 0xB1, 0xB2 }, 1, { 0xB3, 0xB4 } };
static volatile struct B6 b6 = { { 0xC1, 0xC2 }, 1, { 0xC3, 0xC4 } };
static struct B7 b7 = { { 0xD1, 0xD2 }, 1, { 0xD3, 0xD4 } };
static unsigned char after[4] = { 1, 2, 3, 4 };

static void set(int k)
{
    b3.f = 0xEDCBA9u + (unsigned)k;
    b5.f = 0xFEDCBA9876ULL + (unsigned)k;
    b6.f = 0xFEDCBA987654ULL + (unsigned)k;
    b7.f = 0x123456789ABCDEULL - (unsigned)k;
}

static int guards(void)
{
    int bad = 0;
    bad |= b3.lo[0] != 0xA1 || b3.lo[1] != 0xA2 || b3.hi[0] != 0xA3 || b3.hi[1] != 0xA4;
    bad |= b5.lo[0] != 0xB1 || b5.lo[1] != 0xB2 || b5.hi[0] != 0xB3 || b5.hi[1] != 0xB4;
    bad |= b6.lo[0] != 0xC1 || b6.lo[1] != 0xC2 || b6.hi[0] != 0xC3 || b6.hi[1] != 0xC4;
    bad |= b7.lo[0] != 0xD1 || b7.lo[1] != 0xD2 || b7.hi[0] != 0xD3 || b7.hi[1] != 0xD4;
    bad |= after[0] != 1 || after[1] != 2 || after[2] != 3 || after[3] != 4;
    return bad;
}

int main(int argc, char **argv)
{
    (void)argv;
    set(argc);
    printf("%x %llx %llx %llx\n", (unsigned)b3.f, (unsigned long long)b5.f, (unsigned long long)b6.f,
           (unsigned long long)b7.f);
    printf("guards %s\n", guards() ? "CHANGED" : "ok");
    return 0;
}
