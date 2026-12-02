// An unsigned matrix multiply in C over three global arrays: xcc calls its
// integer matrix kernel for the nest and prints what clang's build does.
#include <stdio.h>

#define N 48
static unsigned a[N * N], b[N * N], c[N * N];

int main(int argc, char** argv)
    {
    (void)argv;
    for (unsigned i = 0; i < N * N; i++)
        {
        a[i] = (i * 2654435761u + (unsigned)argc) >> 7;
        b[i] = (i * 40503u) ^ 0x9e3779b9u;
        }
    for (unsigned i = 0; i < N; i++)
        for (unsigned j = 0; j < N; j++)
            {
            unsigned s = 0;
            for (unsigned k = 0; k < N; k++)
                s += a[i * N + k] * b[k * N + j];
            c[i * N + j] = s;
            }
    unsigned h = 0;
    for (unsigned i = 0; i < N * N; i++)
        h = h * 31u + c[i];
    printf("%u %u %u\n", h, c[0], c[N * N - 1]);
    return 0;
    }
