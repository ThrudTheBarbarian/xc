// A loop the outliner lifts, whose values a GPU's fast maths would round
// differently: a float division by 7 and a square root (#1743). It prints a
// checksum of the bits, which must be clang's on the CPU and the GPU.
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define M 4096
static float a[M], r[M];

int main(int argc, char** argv)
{
    (void)argv;
    for (uint32_t i = 0; i < M; i++)
    {
        a[i] = (float)((i * 7u + argc) % 101u) / 7.0f - 3.0f;
        r[i] = sqrtf((float)(i * 13u % 997u) + 0.37f);
    }
    uint32_t h = 0;
    for (uint32_t i = 0; i < M; i++)
    {
        uint32_t u, v;
        memcpy(&u, &a[i], 4);
        memcpy(&v, &r[i], 4);
        h = h * 31u + u;
        h = h * 31u + v;
    }
    printf("%08x\n", h);
    return 0;
}
