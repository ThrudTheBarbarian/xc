#include <stdio.h>
#include <stdint.h>
/* A 16-byte array global defined in the half clang compiles. That half's
   data section is 16-aligned and clang relies on it: at -O2 it stores the
   whole array with one `str q0, [x, _g_77@PAGEOFF]`, which needs the array
   on a 16-byte boundary. The in-house linker packed every data section of
   the object on 8, so with an 8-mod-16 run of zero-fill and strings before
   it the link failed ("a load or store of 16 bytes through @PAGEOFF is not
   aligned", Csmith seed 3652). clang_side touches g_11 and its string first
   so that they come before g_77 in clang's object. */
static int8_t g_11[6];
static uint8_t g_75[9] = {1, 2, 3, 4, 5, 6, 7, 8, 9};
static int32_t g_77[4] = {7, 7, 7, 7};
__attribute__((noinline)) int32_t clang_side(int32_t k)
{   /* left to clang: an initialised array of pointers */
    int32_t a = 1, b = 2;
    int32_t *l[2][3] = {{&a, &b, &a}, {&b, &a, &b}};
    if (g_11[k & 3] != 0) puts("yy");
    g_77[0] = 11; g_77[1] = 22; g_77[2] = 33; g_77[3] = 44;
    return *l[1][1] + k;
}
int main(void)
{
    int s = 0;
    for (int j = 0; j < 6; j++) s += g_11[j];
    printf("g_11 sum %d\n", s);
    for (int j = 0; j < 9; j++) s += g_75[j];
    printf("g_75 sum %d\n", s);
    int32_t r = clang_side(s);
    printf("%d %d %d %d %d\n", r, g_77[0], g_77[1], g_77[2], g_77[3]);
    return 0;
}
