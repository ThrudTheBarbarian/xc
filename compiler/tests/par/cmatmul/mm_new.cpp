// The control for mm_alias.cpp: A, B and C each in a new[] buffer of its
// own, so they are three objects and the nest goes to the matrix kernel;
// the answer is clang++'s.
#include <cstdio>
#include <cstring>
static const unsigned M = 64;
static unsigned bits(float f) { unsigned u; std::memcpy(&u, &f, 4); return u; }
int main()
    {
    float* buf = new float[M * M + 8];
    float* b = new float[M * M];
    for (unsigned i = 0; i < M * M + 8; i++) buf[i] = (float)((i * 7u) % 13u) * 0.5f;
    for (unsigned i = 0; i < M * M; i++) b[i] = (float)((i * 3u) % 5u) - 2.0f;
    float* a = buf;
    float* c = new float[M * M + 8];
    for (unsigned i = 0; i < M * M + 8; i++) c[i] = 0.0f;
    // Twice, with one element of b changed before each product (the nest
    // then has a block of its own before and after it).
    for (unsigned r = 0; r < 2; r++)
        {
        b[r * 5] = b[r * 5] + 1.0f;
        for (unsigned i = 0; i < M; i++)
            for (unsigned j = 0; j < M; j++)
                {
                float s = 0.0f;
                for (unsigned k = 0; k < M; k++)
                    s = s + a[i * M + k] * b[k * M + j];
                c[i * M + j] = s;
                }
        }
    unsigned h = 0;
    for (unsigned i = 0; i < M * M + 8; i++) h = h * 31u + bits(c[i]);
    std::printf("%u\n", h);
    return 0;
    }
