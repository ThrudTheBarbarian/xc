#include <stdio.h>
#include <stdint.h>
/* Loops whose guard is `i <= N` with a constant N (N + 1 trips) are not
   vectorised as if the bound were `i < N`: a map, a sum, a max and a count,
   each over a 9-element array followed by another, which an extra vector step
   would read or overwrite (Csmith 1949). */
static int32_t a[9] = {6, -1, -1, 6, -1, -1, 6, -1, -1};
static int32_t after[4] = {11, 22, 33, 44};
static int32_t b[12] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 100, 200, 300};
__attribute__((noinline)) void map_incl(void) { for (uint64_t i = 0; i <= 8; i++) a[i] ^= (int32_t)0xFFFFFFF8u; }
__attribute__((noinline)) int32_t sum_incl(void) { int32_t s = 0; for (uint64_t i = 0; i <= 8; i++) s += b[i]; return s; }
__attribute__((noinline)) int32_t max_incl(void) { int32_t m = -1000; for (uint32_t i = 0; i <= 8; i++) if (b[i] > m) m = b[i]; return m; }
__attribute__((noinline)) int32_t count_incl(void) { int32_t c = 0; for (uint32_t i = 0; i <= 8; i++) if (b[i] > 4) c++; return c; }
int main(void)
{
    map_incl();
    for (int i = 0; i < 9; i++)
        printf("%d ", a[i]);
    printf("| %d %d %d %d | %d %d %d\n", after[0], after[1], after[2], after[3], sum_incl(), max_incl(), count_incl());
    return 0;
}
