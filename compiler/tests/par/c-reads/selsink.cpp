// A float select whose false value is the one worth computing only when
// chosen: clang's passes write `(g & 1) != 0 ? 0 - u : u` as
// `select (icmp eq (and g, 1), 0), u, (0 - u)`. The reader turns it round
// so that the negation is the true value, which the x86-64 back end
// computes after the select's branch. The running sum keeps the loop
// scalar, as perlin's grad() is in its pixel loop. The answers stay clang++'s for every
// bit of g, for signed zeros, infinities and NaNs.
#include <cstdio>
#include <cstring>

__attribute__((noinline)) static void picks(const unsigned* g, const float* u, const float* v, float* out, int n)
    {
    float s = 0.0f;
    for (int i = 0; i < n; i++)
        {
        float a = (g[i] & 1) != 0 ? 0.0f - u[i] : u[i];
        float b = (g[i] & 2) != 0 ? v[i] / 3.0f : v[i];
        float c = (g[i] & 4) == 0 ? u[i] : u[i] * v[i];
        s = a + b + c + s * 0.5f;
        out[i] = s;
        }
    }

int main()
    {
    const float vals[] = { 0.0f, -0.0f, 1.5f, -2.25f, 1e30f, -1e-30f, __builtin_inff(), __builtin_nanf("") };
    static unsigned g[512];
    static float u[512], v[512], out[512];
    int n = 0;
    for (unsigned k = 0; k < 8; k++)
        for (float x : vals)
            for (float y : vals)
                {
                g[n] = k;
                u[n] = x;
                v[n] = y;
                n++;
                }
    picks(g, u, v, out, n);
    unsigned h = 0;
    for (int i = 0; i < n; i++)
        {
        unsigned bits;
        std::memcpy(&bits, &out[i], 4);
        if (out[i] != out[i])
            bits = 0x7fc00000u;
        h = h * 31u + bits;
        }
    std::printf("%08x\n", h);
    return 0;
    }
