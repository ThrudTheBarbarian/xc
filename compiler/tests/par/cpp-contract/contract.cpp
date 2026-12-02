// Multiply-adds clang contracts (llvm.fmuladd) must round as clang's do, in
// every shape xcc compiles them: map() a loop the vectoriser runs as lanes,
// with a constant addend (#968); reduce() an inner sum of d*d + 0.01f
// reduced in order (#968); orbit() the scalar x*x + y*y and x*x - y*y, whose
// two x*x must not be merged into one product (#966). Each prints a hash of
// its results' bits.
#include <cstdio>
#include <cstring>
#include <cmath>
#include <vector>
static unsigned bits(float f) { unsigned u; std::memcpy(&u, &f, 4); return u; }
static unsigned hash(const std::vector<float>& v)
    {
    unsigned h = 0;
    for (float f : v)
        h = h * 31u + bits(f);
    return h;
    }
__attribute__((noinline)) static void map(float* out, const float* a, const float* b, size_t n)
    {
    for (size_t i = 0; i < n; i++)
        out[i] = a[i] * b[i] + 0.25f;
    }
__attribute__((noinline)) static float reduce(const float* px, float p0, size_t m)
    {
    float s = 0.0f;
    for (size_t j = 0; j < m; j++)
        {
        float d = px[j] - p0;
        float d2 = d * d + 0.01f;
        s = s + d / (d2 * std::sqrt(d2));
        }
    return s;
    }
__attribute__((noinline)) static unsigned orbit(float cx, float cy)
    {
    float x = 0.0f, y = 0.0f;
    unsigned k = 0;
    while (k < 200 && x * x + y * y < 4.0f)
        {
        float xt = x * x - y * y + cx;
        y = 2.0f * x * y + cy;
        x = xt;
        k = k + 1;
        }
    return k * 65599u + bits(x);
    }
int main()
    {
    std::vector<float> a(1003), b(1003), out(1003);
    for (size_t i = 0; i < a.size(); i++)
        {
        // Inputs nothing contracts (a divide, then an add), so they are the
        // same in every build; only the functions under test fuse.
        a[i] = (float)((i * 37) % 101) / 64.0f + 0.3f;
        b[i] = (float)((i * 11) % 89) / 32.0f - 1.1f;
        }
    map(out.data(), a.data(), b.data(), out.size());
    unsigned h1 = hash(out);
    std::vector<float> s(300);
    for (size_t i = 0; i < s.size(); i++)
        s[i] = reduce(a.data(), a[i], 700);
    unsigned h2 = hash(s);
    unsigned h3 = 0;
    for (unsigned i = 0; i < 4096; i++)
        h3 = h3 * 31u + orbit((float)(i % 64) * (3.0f / 64.0f) - 2.0f, (float)(i / 64) * (3.0f / 64.0f) - 1.5f);
    std::printf("%u %u %u\n", h1, h2, h3);
    return 0;
    }
