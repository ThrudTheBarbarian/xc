// madd has no loop, so in a C++ build clang compiles it (xcc reads the
// functions with loops). Built with -mavx2 or -msimd=avx512, it must be
// built for that level too: its multiply-add fuses, as in clang++'s own
// -mavx2 -mfma build.
#include <cstdio>

__attribute__((noinline)) float madd(float a, float b, float c)
    {
    return a * b + c;
    }

int main(int argc, char**)
    {
    float s = 0.0f;
    for (int i = 0; i < 1000; i++)
        s = madd(s, 0.999f + (float)argc * 1e-7f, (float)i * 0.1f);
    unsigned bits;
    __builtin_memcpy(&bits, &s, 4);
    std::printf("%08x\n", bits);
    return 0;
    }
