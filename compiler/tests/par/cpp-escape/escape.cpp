// An escape-time loop over a std::vector, counted by a size_t (a 64-bit
// counter) and stored through the vector's data pointer at zext(i): the
// shape C++ hands the outer-loop vectoriser. render() runs as lanes with
// the counter in 32 bits; count() with a bound past 2^31 must give the same
// answer through the scalar loop the vector head's guard falls back to.
// shapes() adds a 32-bit int (`int x = i % W`), a parity test on the counter
// choosing the inner loop's limit, and walk() a signed int counter running
// through negative values, stored at sext(i). pull() is nbody's shape: a
// counted inner loop over size_t j to a run-time m, reading arrays through
// pointers; run with them apart (lanes), with the store overlapping a read
// range and with m = 0 (both left to the scalar loop by the vector head).
// chain() reads in[i] and stores out[i], called with out = in + 1 (each store
// feeds the next item's read: the guard must hand it to the scalar loop);
// shift() reads in[i + 1], an index the guard cannot range, so it is never
// laned, and must give the scalar answer called with out = in + 1 too.
// convv() is a convolution over std::vectors (clang reloads x's data pointer
// every outer trip and addresses x[i + k] as (x + i)[k]); convp() the same
// through pointers, called apart and with out overlapping x. castrow() reads
// ((float*)((char*)x + 4*i))[k]: the row address and the inner index count
// in different units, so it is never laned.
#include <cstdio>
#include <cstdlib>
#include <vector>
static const unsigned W = 256;
static void render(std::vector<unsigned>& counts)
    {
    for (size_t i = 0; i < counts.size(); i++)
        {
        float cx = (float)(i % W) * (3.0f / (float)W) - 2.0f;
        float cy = (float)(i / W) * (3.0f / (float)W) - 1.5f;
        float x = 0.0f, y = 0.0f;
        unsigned k = 0;
        while (k < 64 && x * x + y * y < 4.0f)
            {
            float xt = x * x - y * y + cx;
            y = 2.0f * x * y + cy;
            x = xt;
            k = k + 1;
            }
        counts[i] = k;
        }
    }
static unsigned count(size_t n)
    {
    unsigned total = 0;
    for (size_t i = 0; i < n; i++)
        {
        float x = (float)(i & 7);
        unsigned k = 0;
        while (k < 3 && x < 2.0f)
            {
            x = x + 1.0f;
            k = k + 1;
            }
        total = total + k;
        }
    return total;
    }
static void shapes(std::vector<unsigned>& out)
    {
    for (size_t i = 0; i < out.size(); i++)
        {
        int x = (int)(i % W);
        unsigned lim = (i & 1) == 0 ? 9u : 5u;
        float v = (float)x * 0.25f;
        unsigned k = 0;
        while (k < lim && v < 40.0f)
            {
            v = v * 1.5f + 0.5f;
            k = k + 1;
            }
        out[i] = k;
        }
    }
static void walk(unsigned* p, int lo, int hi)
    {
    for (int i = lo; i < hi; i++)
        {
        float v = (float)(i & 15) - 4.0f;
        unsigned k = 0;
        while (k < 12 && v < 30.0f)
            {
            v = v * 1.25f + 1.0f;
            k = k + 1;
            }
        p[i] = k;
        }
    }
#include <cmath>
#include <cstring>
static void pull(float* out, const float* px, const float* w, size_t n, size_t m)
    {
    for (size_t i = 0; i < n; i++)
        {
        float a = 0.0f;
        for (size_t j = 0; j < m; j++)
            {
            float d = px[j] - px[i];
            // Two statements: clang contracts none of pull (whose inner loop
            // the map vectoriser takes, a separate question from the guard).
            float dd = d * d;
            float d2 = dd + 0.01f;
            a = a + w[j] * d / (d2 * std::sqrt(d2));
            }
        out[i] = a;
        }
    }
static void chain(float* out, const float* in, size_t n)
    {
    for (size_t i = 0; i < n; i++)
        {
        float v = in[i];
        unsigned k = 0;
        while (k < 8 && v < 10.0f)
            {
            v = v * 1.5f + 1.0f;
            k = k + 1;
            }
        out[i] = v + (float)k;
        }
    }
static void shift(float* out, const float* in, size_t n)
    {
    for (size_t i = 0; i < n; i++)
        {
        float v = in[i + 1];
        unsigned k = 0;
        while (k < 8 && v < 10.0f)
            {
            v = v * 1.5f + 1.0f;
            k = k + 1;
            }
        out[i] = v + (float)k;
        }
    }
static void convv(const std::vector<float>& x, const std::vector<float>& w, std::vector<float>& out)
    {
    for (size_t i = 0; i < out.size(); i++)
        {
        float s = 0.0f;
        for (size_t k = 0; k < w.size(); k++)
            s = s + w[k] * x[i + k];
        out[i] = s;
        }
    }
static void convp(float* out, const float* x, const float* w, size_t n, size_t kk)
    {
    for (size_t i = 0; i < n; i++)
        {
        float s = 0.0f;
        for (size_t k = 0; k < kk; k++)
            s = s + w[k] * x[i + k];
        out[i] = s;
        }
    }
static void castrow(const std::vector<float>& x, const std::vector<float>& w, std::vector<float>& out)
    {
    for (size_t i = 0; i < out.size(); i++)
        {
        const float* row = (const float*)((const char*)x.data() + 4 * i);
        float s = 0.0f;
        for (size_t k = 0; k < w.size(); k++)
            s = s + w[k] * row[k];
        out[i] = s;
        }
    }
static unsigned fold(const float* v, size_t n)
    {
    // The bits of every value, so the comparison is exact.
    unsigned h = 0;
    for (size_t i = 0; i < n; i++)
        {
        unsigned u;
        std::memcpy(&u, &v[i], 4);
        h = h * 31u + u;
        }
    return h;
    }
int main(int argc, char** argv)
    {
    std::vector<unsigned> counts((size_t)W * W);
    render(counts);
    unsigned sum = 0, odd = 0;
    for (size_t i = 0; i < counts.size(); i++)
        {
        sum = sum + counts[i] * (unsigned)(i % 7 + 1);
        odd = odd + (counts[i] & 1);
        }
    std::vector<unsigned> sh(5003);
    shapes(sh);
    std::vector<unsigned> wk(301);
    walk(wk.data() + 100, -100, 201);
    unsigned s2 = 0;
    for (size_t i = 0; i < sh.size(); i++)
        s2 = s2 + sh[i] * (unsigned)(i % 5 + 1);
    for (size_t i = 0; i < wk.size(); i++)
        s2 = s2 + wk[i] * (unsigned)(i % 3 + 2);
    std::vector<float> px(600), w(600), out(600);
    for (size_t i = 0; i < px.size(); i++)
        {
        px[i] = (float)((i * 37) % 101) * 0.05f;
        w[i] = 1.0f + (float)(i % 5);
        }
    pull(out.data(), px.data(), w.data(), 500, 500);
    unsigned p1 = fold(out.data(), 500);
    std::vector<float> buf(px);
    pull(buf.data() + 3, buf.data(), w.data(), 400, 500);
    unsigned p2 = fold(buf.data(), 600);
    pull(out.data(), px.data(), w.data(), 500, 0);
    unsigned p3 = fold(out.data(), 500);
    std::vector<float> c1(px), c2(px);
    chain(c1.data() + 1, c1.data(), 500);
    shift(c2.data() + 1, c2.data(), 500);
    p3 = p3 * 31u + fold(c1.data(), 600) * 7u + fold(c2.data(), 600);
    std::vector<float> cx(px), cw(w.begin(), w.begin() + 16), co(500);
    convv(cx, cw, co);
    p3 = p3 * 31u + fold(co.data(), 500);
    convp(co.data(), cx.data(), cw.data(), 500, 16);
    p3 = p3 * 31u + fold(co.data(), 500);
    convp(cx.data() + 2, cx.data(), cw.data(), 400, 16);
    p3 = p3 * 31u + fold(cx.data(), 600);
    castrow(cx, cw, co);
    p3 = p3 * 31u + fold(co.data(), 500);
    size_t n = argc > 1 ? (size_t)strtoull(argv[1], 0, 10) : (size_t)1000003;
    std::printf("%u %u %u %u %u %u %u\n", sum, odd, s2, p1, p2, p3, count(n));
    return 0;
    }
