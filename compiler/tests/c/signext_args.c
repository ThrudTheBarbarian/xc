#include <stdio.h>
#include <stdint.h>
/* Signed and unsigned narrow arguments passed from code xcc compiles to a
   function clang compiles. clang marks a signed one `signext` and an
   unsigned one `zeroext`, and reads the whole register: on x86-64, xcc
   passed every narrow argument zero-extended, so -1 as an int16_t arrived
   as 65535 (Csmith seeds 1264 and 2200). */
static int64_t seen;
__attribute__((noinline)) int32_t clang_side(uint16_t u16, int16_t i16, int8_t i8, uint8_t u8)
{   /* left to clang: an initialised array of pointers */
    int32_t a = 1, b = 2;
    int32_t *l[2][3] = {{&a, &b, &a}, {&b, &a, &b}};
    seen = i16;
    return *l[1][1] + i8 * 1000 + u16 + u8 * 100000;
}
int main(void)
{
    volatile int32_t m1 = -1, m5 = -5;
    int32_t r = clang_side((uint16_t)m1, (int16_t)m1, (int8_t)m5, (uint8_t)m1);
    printf("%d %lld\n", r, (long long)seen);
    r = clang_side(7, (int16_t)(m1 * 300), (int8_t)(m1 * 100), 3);
    printf("%d %lld\n", r, (long long)seen);
    return 0;
}
