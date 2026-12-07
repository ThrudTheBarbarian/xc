// cpp-handler-loops/loops.cpp: hot loops in C++ functions that have
// exception handlers (#1034). Each function below has an invoke, a landing
// pad and a resume; xcc runs LICM and the vectoriser on them.
#include <cstdio>
#include <stdexcept>

static float a[4096], b[4096];
static int v[4096];
static volatile int fail_at = -1;

__attribute__((noinline)) static int may(int i)
{
    if (i == fail_at)
        throw std::runtime_error("may");
    return i & 7;
}

struct Guard
{
    int* n;
    ~Guard() { (*n)++; }
};

// A map and a sum, with a destructor to run if may() throws: the loops
// themselves have no call.
__attribute__((noinline)) static float mapsum(int k, int* done)
{
    Guard g{done};
    int s = may(k);
    for (int i = 0; i < 4096; i++)
        a[i] = b[i] * 2.0f + (float)s;
    float t = 0.0f;
    for (int i = 0; i < 4096; i++)
        t += a[i];
    return t;
}

// The loop is entered straight from the invoke's normal edge.
__attribute__((noinline)) static long entered(int k)
{
    long s = 0;
    try
        {
        int n = may(k) + 4000;
        for (int i = 0; i < n; i++)
            s += v[i];
        }
    catch (const std::exception&)
        {
        s = -1;
        }
    return s;
}

// A try and catch inside the loop: its landing pad is in the loop body, and
// the invariant load of v[k] stays correct around it.
__attribute__((noinline)) static long caught(int k)
{
    long s = 0, c = 0;
    for (int i = 0; i < 64; i++)
        {
        try
            {
            s += may(i) * v[k];
            }
        catch (const std::exception&)
            {
            c += v[k];
            }
        }
    return s * 1000 + c;
}

int main()
{
    for (int i = 0; i < 4096; i++)
        {
        b[i] = (float)(i % 13) * 0.5f;
        v[i] = (i * 7) % 11;
        }
    int done = 0;
    float t = 0.0f;
    for (int k = 0; k < 8; k++)
        t += mapsum(k, &done);
    long e = entered(3), c = caught(5);
    fail_at = 3;
    long e2 = entered(3), c2 = caught(5);
    try
        {
        mapsum(3, &done);
        }
    catch (const std::exception&)
        {
        done += 100;
        }
    std::printf("%.1f %d %ld %ld %ld %ld\n", t, done, e, c, e2, c2);
    return 0;
}
