// Loops in functions an exception passes through: each function owns an
// object whose destructor must run as the exception leaves it, and calls
// that may throw (a vector's allocation) before and after its loops. One
// throws after its loops, one from inside a loop, one never; main catches.
// xcc reads these functions with their handlers and takes the loops that
// hold no handler where they are.
#include <cstdio>
#include <stdexcept>
#include <string>
#include <vector>

static int gDestroyed = 0;

struct Guard
    {
    const char* name;
    explicit Guard(const char* n) : name(n) {}
    ~Guard() { gDestroyed++; std::printf("~%s\n", name); }
    };

// Loops between calls that may throw; a throw after them.
static double after(const std::vector<double>& a, int n, bool late)
    {
    Guard g("after");
    std::vector<double> b(n);
    for (int i = 0; i < n; i++)
        b[i] = a[i] * 2.0 + 1.0;
    std::vector<double> c(n);
    for (int i = 0; i < n; i++)
        c[i] = b[i] * b[i] - a[i];
    double s = 0;
    for (int i = 0; i < n; i++)
        s += c[i];
    if (late)
        throw std::runtime_error("after the loops");
    return s;
    }

static int check(int i, int at)
    {
    if (i == at)
        throw std::out_of_range("inside the loop");
    return i & 7;
    }

// A loop that throws from inside (it stays as written), then one that
// does not, in the same function.
static long inside(const std::vector<double>& a, int n, int at)
    {
    Guard g("inside");
    std::vector<long> t(n);
    for (int i = 0; i < n; i++)
        t[i] = (long)a[i] + check(i, at);
    std::vector<long> u(n);
    for (int i = 0; i < n; i++)
        u[i] = t[i] * 3 + i;
    long s = 0;
    for (int i = 0; i < n; i++)
        s += u[i];
    return s;
    }

// A string and a vector on the unwind path, a loop over both.
static unsigned mixed(int n)
    {
    Guard g("mixed");
    std::string name = "loops in a function with handlers";
    std::vector<unsigned> h(n);
    for (int i = 0; i < n; i++)
        h[i] = (unsigned)i * 2654435761u;
    unsigned x = 0;
    for (int i = 0; i < n; i++)
        x ^= h[i] + (unsigned)name.size();
    return x;
    }

// A range-for over a vector straight after the loop that fills it (the
// fill's exit test leads into the range-for's header), then a throw.
static long ranged(int n, bool late)
    {
    Guard g("ranged");
    std::vector<long> a(n);
    for (int i = 0; i < n; i++)
        a[i] = (long)i * 3 - 7;
    long s = 0;
    for (long x : a)
        s += x;
    if (late)
        throw std::length_error("after the range");
    return s;
    }

int main()
    {
    const int n = 1 << 16;
    std::vector<double> a(n);
    for (int i = 0; i < n; i++)
        a[i] = (double)(i % 1000) * 0.5;
    std::printf("after: %.1f\n", after(a, n, false));
    try
        {
        after(a, n, true);
        std::printf("not reached\n");
        }
    catch (const std::runtime_error& e)
        {
        std::printf("caught: %s\n", e.what());
        }
    std::printf("inside: %ld\n", inside(a, n, -1));
    try
        {
        inside(a, n, n / 2);
        std::printf("not reached\n");
        }
    catch (const std::out_of_range& e)
        {
        std::printf("caught: %s\n", e.what());
        }
    std::printf("mixed: %u\n", mixed(n));
    std::printf("ranged: %ld\n", ranged(n, false));
    try
        {
        ranged(n, true);
        std::printf("not reached\n");
        }
    catch (const std::length_error& e)
        {
        std::printf("caught: %s\n", e.what());
        }
    std::printf("destroyed: %d\n", gDestroyed);
    return 0;
    }
