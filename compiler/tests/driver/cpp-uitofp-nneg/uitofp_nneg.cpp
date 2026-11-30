#include <cstdio>
#include <cstddef>
/* After the passes the C++ path runs, clang marks an unsigned-to-float
   conversion `uitofp nneg` where it knows the operand is not negative: here
   i % 2048 and i >> 11 on a size_t. The reader takes those as signed
   conversions (#705). A u64 that may have its top bit set is not marked, and
   keeps the unsigned conversion. The loops make the functions xcc's to
   compile. */
__attribute__((noinline)) float pixels(size_t from, size_t to)
{
    float s = 0.0f;
    for (size_t i = from; i < to; i++)
        s = s + (float)(i % 2048) + (float)(i >> 11) * 0.5f;
    return s;
}
__attribute__((noinline)) double bigs(const unsigned long long* v, size_t n)
{
    double s = 0.0;
    for (size_t i = 0; i < n; i++)
        s = s + (double)v[i];
    return s;
}
int main()
{
    unsigned long long v[3] = {18446744073709551615ull, 9223372036854775808ull, 12ull};
    std::printf("%.1f %.1f %.0f %.0f\n", (double)pixels(4194303, 4194304), (double)pixels(4190000, 4194304),
                bigs(v, 1), bigs(v, 3));
    return 0;
}
