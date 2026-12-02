// A float matrix multiply in C over three global arrays: xcc calls its matrix
// kernel for the nest and prints what clang's build does.
#include <stdio.h>

#define N 64
static float a[N * N], b[N * N], c[N * N];

int main(int argc, char** argv)
    {
    (void)argv;
    for (int i = 0; i < N * N; i++)
        {
        a[i] = (float)((i * 7 + argc) % 13) - 6.0f;
        b[i] = (float)((i * 5 + 3) % 11) - 5.0f;
        }
    for (unsigned i = 0; i < N; i++)
        for (unsigned j = 0; j < N; j++)
            {
            float s = 0.0f;
            for (unsigned k = 0; k < N; k++)
                s += a[i * N + k] * b[k * N + j];
            c[i * N + j] = s;
            }
    double t = 0;
    for (int i = 0; i < N * N; i++)
        t += c[i] * (double)(i % 7 + 1);
    printf("%.1f %.1f %.1f\n", t, c[0], c[N * N - 1]);
    return 0;
    }
