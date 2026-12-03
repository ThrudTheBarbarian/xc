/* A multiply-add in a function with no loop, which xcc reads: on x86-64 it
   must fuse exactly when clang's build for the same level does. */
#include <stdio.h>
#include <stdint.h>
#include <string.h>

static uint32_t bits(float f)
    {
    uint32_t u;
    memcpy(&u, &f, 4);
    return u;
    }

/* A multiply-add with no loop. */
__attribute__((noinline)) float madd(float a, float b, float c)
    {
    return a * b + c;
    }

int main(int argc, char** argv)
    {
    (void)argv;
    uint32_t h = 0;
    for (int k = 1; k < 2000; k++)
        {
        float a = (float)(k + argc) / 7.0f;
        float b = (float)(k * 3 + 1) / 11.0f;
        float c = -(float)(k * k % 997) / 3.0f;
        h = h * 31u + bits(madd(a, b, c));
        }
    printf("%08x\n", h);
    return 0;
    }
