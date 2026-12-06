// A function with a handler (a try/catch in its loop) and a multiply-add:
// xcc reads it with its handler and gives it its CPU-level copies too
// (#1034), so it fuses exactly when clang++'s build for the same level does.
// may() throws for some of the values, so the handler runs.
#include <cstdio>
#include <cstring>
#include <cstdint>
static uint32_t bits(float f) { uint32_t u; std::memcpy(&u, &f, 4); return u; }
__attribute__((noinline)) float may(float x) { if (x > 300.0f) throw (int)x; return x; }
// A handler, a loop and a multiply-add: xcc reads it with its handler.
__attribute__((noinline)) float caught(float a, float b, float c, int n)
    {
    float s = c;
    for (int i = 0; i < n; i++)
        {
        try { s = may(a + (float)i) * b + s; }
        catch (int v) { s = s * 0.5f + (float)v; }
        }
    return s;
    }
int main(int argc, char**)
    {
    uint32_t h = 0;
    for (int k = 1; k < 300; k++)
        h = h * 31u + bits(caught((float)(k * 7 + argc) / 3.0f, (float)(k + 1) / 11.0f, -(float)(k % 97) / 3.0f, 8));
    std::printf("%08x\n", h);
    return 0;
    }
