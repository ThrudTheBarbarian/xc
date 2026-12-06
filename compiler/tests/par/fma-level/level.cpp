// Two functions with a multiply-add: clangs, with a loop, which xcc reads
// and optimises, and xccs, with no loop, which the C++ build leaves to clang
// (xcc reads the functions with loops). clangs calls a function that may
// throw but has no handler of its own: a function with one is not optimised
// yet (#1034), so it would get no FMA copy. On x86-64 each must fuse
// exactly when clang++'s build for the same level does: with FMA on a CPU
// that has it, not at the base level.
#include <cstdio>
#include <cstdint>
#include <cstring>

static uint32_t bits(float f)
    {
    uint32_t u;
    std::memcpy(&u, &f, 4);
    return u;
    }

__attribute__((noinline)) float may(float x)
    {
    if (x < -1e30f)
        throw 1;
    return x;
    }

// A loop. n is 1. The product varies with i, so it stays beside its add:
// a loop-invariant product is hoisted out of the loop and no longer fuses
// with the add, which C allows, though clang -mfma keeps the pair.
__attribute__((noinline)) float clangs(float a, float b, float c, int n)
    {
    float s = c;
    for (int i = 0; i < n; i++)
        s = may(a + (float)i) * b + s;
    return s;
    }

// No loop: clang compiles it.
__attribute__((noinline)) float xccs(float a, float b, float c)
    {
    return a * b + c;
    }

int main(int argc, char**)
    {
    uint32_t h1 = 0, h2 = 0;
    for (int k = 1; k < 2000; k++)
        {
        float a = (float)(k + argc) / 7.0f;
        float b = (float)(k * 3 + 1) / 11.0f;
        float c = -(float)(k * k % 997) / 3.0f;
        h1 = h1 * 31u + bits(clangs(a, b, c, argc));
        h2 = h2 * 31u + bits(xccs(a, b, c));
        }
    std::printf("%08x %08x\n", h1, h2);
    return 0;
    }
