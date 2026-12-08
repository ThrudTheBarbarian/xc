// Variadic functions (clang compiles them) called from functions xcc
// compiles: ints, long longs and doubles in one call, no variadic
// arguments at all, and a float promoted to double. The callee's switch
// and arithmetic use instructions xcc's own code never does.
#include <stdarg.h>

long long total(int n, ...) {
  va_list ap; va_start(ap, n);
  long long s = 0;
  for (int i = 0; i < n; i++) {
    switch (va_arg(ap, int)) {
    case 0: s += va_arg(ap, int); break;
    case 1: s += va_arg(ap, long long); break;
    case 2: s += (long long)(__builtin_floor(va_arg(ap, double)) * 10); break;
    case 3: s += (long long)(__builtin_ceil(va_arg(ap, double)) * 100); break;
    case 4: s += (long long)(__builtin_fabs(va_arg(ap, double)) + __builtin_trunc(-2.5)); break;
    default: s += __builtin_popcount((unsigned)va_arg(ap, int)) + __builtin_clz(1u); break;
    }
  }
  va_end(ap);
  return s;
}

double scaled(double k, ...) {
  va_list ap; va_start(ap, k);
  double r = 0;
  for (double x = va_arg(ap, double); x != 0; x = va_arg(ap, double))
    r += __builtin_copysign(x * k, x) + __builtin_nearbyint(x);
  va_end(ap);
  return r;
}

int main(void) {
  long long a = total(6, 0, 5, 1, 100000000000LL, 2, 2.5, 3, 1.25, 4, -7.75, 9, 0xff);
  long long b = total(0);
  float f = 1.25f;
  double c = scaled(2.0, 1.5, (double)f, -3.0, 0.0);
  return (int)((a + b + (long long)(c * 4)) % 251);
}
