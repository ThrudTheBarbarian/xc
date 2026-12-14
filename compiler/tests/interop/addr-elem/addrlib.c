/* addrlib.c — C, built by clang, that writes through the pointer an xc
   program passes as &a[i] (#1557): element i of the array, at full width. */
#include <stdint.h>

void c_fill16(int16_t* a, int n, int16_t v)
{
    for (int i = 0; i < n; i++)
        a[i] = v;
}

void c_fill64(int64_t* a, int n, int64_t v)
{
    for (int i = 0; i < n; i++)
        a[i] = v;
}

void c_filld(double* a, int n, double v)
{
    for (int i = 0; i < n; i++)
        a[i] = v;
}
