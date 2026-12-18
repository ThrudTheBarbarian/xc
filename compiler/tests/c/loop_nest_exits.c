#include <stdio.h>
#include <stdint.h>
/* #1713, #1719: loop nests whose innermost loop leaves through `break` as well
   as through its test. hoisted(): an inner loop that also leaves from its body
   was hoisted ahead of the outer loop as if it had one exit (-O2 gave 26, not
   20). unrolled(): with a call in the outer body, a one-block loop body that
   the break also enters was unrolled and spliced out from under that branch.
   csmith_18(): a function from Csmith seed 9017919, the shape that crashed the
   arm64 back end on the dangling branch. */
static int g = 3;
static int calls;
__attribute__((noinline)) static int touch(int v) { calls = calls + v; return calls; }
__attribute__((noinline)) static int hoisted(int *p, unsigned a, unsigned b)
{
    int x = 0;
    int l[5] = { 1, 1, 1, 1, 1 };
    for (b = 0; b <= 6; b += 1)
        for (a = 0; a <= 6; a += 1)
            for (x = 6; x >= 0; x -= 1)
            {
                int *q = p;
                (void)q;
                if (l[4])
                    break;
            }
    return x + (int)a + (int)b;
}
__attribute__((noinline)) static int unrolled(int *p, unsigned a, unsigned b)
{
    int x = 0;
    int l[5] = { 1, 1, 1, 1, 1 };
    for (b = 0; b <= 6; b += 1)
    {
        touch(1);
        for (a = 0; a <= 6; a += 1)
            for (x = 6; x >= 0; x -= 1)
            {
                int *q = p;
                (void)q;
                if (l[4])
                    break;
            }
    }
    return x + (int)a + (int)b + calls;
}
static int32_t g_12[4][2][5];
static uint16_t g_41 = 7;
static uint16_t *g_40 = &g_41;
static uint16_t **g_39 = &g_40;
static int8_t g_159[10][1] = {{0x6F},{0x45}};
__attribute__((noinline)) static uint16_t **func_36(int64_t p_37, uint16_t **p_38) { calls = calls + 1 + (int)p_37; return p_38; }
static int8_t  csmith_18(uint32_t  p_19, int32_t * p_20, int8_t  p_21, uint32_t  p_22)
{ /* block id: 8 */
    int32_t *l_29[3][6][2] = {{{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]}},{{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]}},{{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]},{&g_12[3][0][4],&g_12[3][0][4]}}};
    int32_t l_30 = 0xF9D6D6F5L;
    int32_t l_32[6][6] = {{(-4L),(-4L),(-3L),(-1L),2L,(-1L)},{0xF6C300DCL,(-4L),0xF6C300DCL,0L,(-3L),(-3L)},{4L,0xF6C300DCL,0xF6C300DCL,4L,(-4L),(-1L)},{(-1L),4L,(-3L),4L,(-1L),0L},{4L,(-1L),0L,0L,(-1L),4L},{0xF6C300DCL,4L,(-4L),(-1L),(-4L),4L}};
    uint16_t l_33 = 0x5FEDL;
    uint16_t l_254 = 0UL;
    int i, j, k;
    ++l_33;
    for (p_22 = 0; (p_22 <= 6); p_22 += 1)
    { /* block id: 12 */
        uint16_t ***l_252 = &g_39;
        int32_t l_253[5] = {0xD7064778L,0xD7064778L,0xD7064778L,0xD7064778L,0xD7064778L};
        int i;
        (*l_252) = func_36(g_12[3][0][4], g_39);
        --l_254;
        for (p_19 = 0; (p_19 <= 6); p_19 += 1)
        { /* block id: 121 */
            for (l_30 = 6; (l_30 >= 0); l_30 -= 1)
            { /* block id: 124 */
                int32_t **l_259 = (void*)0;
                int32_t *l_260 = &l_32[1][4];
                l_260 = p_20;
                if (l_253[4])
                    break;
            }
        }
    }
    return g_159[1][0];
}
int main(void)
{
    int32_t v = 5;
    printf("hoisted %d\n", hoisted(&g, 0, 0));
    printf("unrolled %d\n", unrolled(&g, 0, 0));
    calls = 0;
    printf("csmith_18 %d %d\n", (int)csmith_18(1, &v, 2, 3), calls);
    return 0;
}
