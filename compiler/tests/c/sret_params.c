#include <stdio.h>
#include <stdint.h>
/* Functions returning a struct larger than 16 bytes, which arm64 returns
   through a hidden pointer in x8, with narrow integer parameters beside
   pointers. The other parameters arrive from x0 as if the hidden one were
   not there; homing them as if it were made the prologue overwrite a pointer
   with the byte before it (Csmith seeds 1005 and 1175). */
struct Big { int16_t a; uint64_t b; uint32_t c; };
static struct Big byte_ptr(uint8_t k, int32_t *p) { struct Big r = {k, 2, 3}; *p = 5; return r; }
static struct Big ptr_short(int32_t *p, int16_t d) { struct Big r = {d, 4, 5}; *p += d; return r; }
static struct Big four(uint8_t k, int32_t *q, int32_t *p, int16_t d)
{
    struct Big r = {(int16_t)(k + d), 6, 7};
    *p |= 0x30; *q += 1;
    return r;
}
static struct Big seven(uint8_t a, uint16_t b, int32_t *p, int8_t c, uint32_t d, int64_t *e, uint8_t f)
{
    struct Big r = {(int16_t)(a + b + c + f), (uint64_t)*e + d, 9};
    *p = a * 3 + f; *e = -1;
    return r;
}
int main(void)
{
    int32_t x = 0, y = 0;
    int64_t z = 40;
    struct Big s = byte_ptr(255, &x);
    printf("%d %d %llu %u\n", x, s.a, (unsigned long long)s.b, s.c);
    s = ptr_short(&x, -3);
    printf("%d %d %llu %u\n", x, s.a, (unsigned long long)s.b, s.c);
    s = four(200, &y, &x, 11);
    printf("%d %d %d %llu %u\n", x, y, s.a, (unsigned long long)s.b, s.c);
    s = seven(1, 300, &x, -2, 7, &z, 250);
    printf("%d %lld %d %llu %u\n", x, (long long)z, s.a, (unsigned long long)s.b, s.c);
    return 0;
}
