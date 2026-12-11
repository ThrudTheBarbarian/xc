// wide.cpp — the wide and odd types: __int128 arithmetic and shifts, long
// double, bitfields of several widths and signedness, and type punning
// through a union.
#include <cstdio>
#include <cstdint>
struct Bits { unsigned a : 3; unsigned b : 7; signed c : 5; unsigned long long d : 40; };
union U { float f; uint32_t u; };
int main() {
    __int128 x = (__int128)1 << 100; x += 12345; unsigned __int128 y = (unsigned __int128)x * 3;
    long double ld = 1.0L / 3.0L; ld = ld * 3.0L - 1.0L;
    Bits bs{5, 100, -7, 0xABCDEF1234ULL}; bs.a += 4; bs.c -= 9;
    U u; u.f = 1.5f;
    printf("%llx %llx %d %u %u %d %llx %x\n", (unsigned long long)(x >> 64), (unsigned long long)y, ld == 0.0L, bs.a, bs.b, bs.c, (unsigned long long)bs.d, u.u);
}
