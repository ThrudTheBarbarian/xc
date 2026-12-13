// libm-linux.c — SOURCE for support/x86_64/runtime/libmgen-linux.s, the maths
// library of the self-hosted x86-64 Linux target. Compiled to assembly ONCE, by
// hand, and the .s is checked in — see rt-linux.c for the same arrangement and
// the regeneration command (identical but for the file names).
//
// The xtc standard library declares sin/cos/tan/atan/log/exp/pow/sqrt as libc
// and calls them directly (support/x86_64/lib/Math.xc). With no libc there is
// nothing to call, so they are implemented here.
//
// Accuracy: worst error in ulps against glibc's long double functions (so
// against the true value), 200000 samples per range, over the whole range of
// each function's argument as well as near 1:
//   sin 0.76    cos 0.76    tan 0.93    (any argument, up to 1.7e308)
//   atan 0.75   asin 0.83   acos 0.87   atan2 1.25
//   log 0.81    log2 0.77   log10 0.66  exp 1.11
//   sinh 1.55   cosh 1.48   tanh 1.51   hypot 0.57   cbrt 0.73
//   floor, ceil, round, trunc and fmod exact; sqrt is the instruction.
// pow is exp(b log a), within a few ulps for moderate results.
// The special cases (NaN, the infinities, -0, subnormals) follow IEEE 754
// and C's Annex F for sin, cos, tan, atan, log and the functions added for
// #1469; exp and pow handle them only where they fall out naturally.
// This is the maths library for programs linked without a C library; one
// linked with glibc, musl or the Windows runtime uses that library's.
//
// Freestanding: no #include, and sqrt is the hardware instruction rather than a
// library call.
//
// Regenerate BOTH after any edit (these flags reproduce the checked-in files
// exactly; then put back each file's licence header):
//   clang -S -O1 -masm=intel -fno-stack-protector -fomit-frame-pointer \
//         -fno-asynchronous-unwind-tables -fno-jump-tables -ffreestanding \
//         -fno-pic -target x86_64-unknown-linux-gnu \
//         -o support/x86_64/runtime/libmgen-linux.s src/xtc/support-src/libm-linux.c
//   clang -S -O1 -masm=intel -fno-stack-protector -fomit-frame-pointer \
//         -fno-asynchronous-unwind-tables -fno-jump-tables -ffreestanding \
//         -target x86_64-windows-gnu \
//         -o support/win64/runtime/libmgen-win64.s src/xtc/support-src/libm-linux.c

typedef unsigned long long uint64_t; // long is 32-bit under Windows LLP64
typedef long long int64_t;

#define PI 3.14159265358979323846
#define TWO_PI 6.28318530717958647693
#define HALF_PI 1.57079632679489661923
#define LN2 0.69314718055994530942
// ln 2 split so that k * LN2_HI is exact for every k exp can reach (the low
// bits of LN2_HI are zero), and the reduction loses nothing (Cody-Waite).
#define LN2_HI 6.93147180369123816490e-01 // 0x3FE62E42FEE00000
#define LN2_LO 1.90821492927058770002e-10 // 0x3DEA39EF35793C76
#define INV_LN2 1.44269504088896340736

static double asDouble(uint64_t b)
    {
        union {
        uint64_t i;
        double d;
        } u;
    u.i = b;
    return u.d;
    }
static uint64_t asBits(double d)
    {
        union {
        uint64_t i;
        double d;
        } u;
    u.d = d;
    return u.i;
    }

// The instruction itself: __builtin_sqrt compiles to a call to sqrt where
// errno is kept for maths functions, and here that call is this function, so
// it never returned (#672). The template names its operands in both
// dialects ({AT&T|Intel}): the runtime is generated with -masm=intel, and
// once sqrt is inlined into a caller the two registers differ.
double sqrt(double x)
    {
    double r;
    __asm__("sqrtsd {%1, %0|%0, %1}" : "=x"(r) : "x"(x));
    return r;
    }
float sqrtf(float x)
    {
    float r;
    __asm__("sqrtss {%1, %0|%0, %1}" : "=x"(r) : "x"(x));
    return r;
    }

// floor, without libm: for anything past 2^52 every double is already integral.
static double xfloor(double x)
    {
    if (x != x || x >= 4503599627370496.0 || x <= -4503599627370496.0)
        return x;
    double t = (double)(int64_t)x;
    return (t > x) ? t - 1.0 : t;
    }

#define PIO2_HI 1.57079632679489655800e+00
#define PIO2_LO 6.12323399573676603587e-17

// a * b exactly, as hi + lo (Dekker: each split in two 26-bit halves)
static void twoProd(double a, double b, double *hi, double *lo)
    {
    double p = a * b;
    double as = a * 134217729.0, ah = as - (as - a), al = a - ah;
    double bs = b * 134217729.0, bh = bs - (bs - b), bl = b - bh;
    *hi = p;
    *lo = ((ah * bh - p) + ah * bl + al * bh) + al * bl;
    }

// ── sin / cos / tan ────────────────────────────────────────────────────────
// The argument is reduced to r + rr in [-pi/4, pi/4] plus a quadrant, then
// sin and cos of r + rr come from minimax polynomials that take the tail rr
// into account. The reduction (Payne-Hanek) is exact enough for every double:
// x * 2/pi is formed with the bits of 2/pi that matter for x's exponent, as
// a 256-bit integer product, so the reduced value keeps its full precision
// even for an x a hair from a multiple of pi/2 or as large as 1e308.

// Bits 64k+1 .. 64k+64 of 2/pi after the binary point. A switch, not a
// table: this file is built -fno-pic and linked into position-independent
// programs, where an indexed table would need an absolute address.
static uint64_t twoOverPi(int k)
    {
    switch (k)
        {
    case 0:
        return 0xA2F9836E4E441529ULL;
    case 1:
        return 0xFC2757D1F534DDC0ULL;
    case 2:
        return 0xDB6295993C439041ULL;
    case 3:
        return 0xFE5163ABDEBBC561ULL;
    case 4:
        return 0xB7246E3A424DD2E0ULL;
    case 5:
        return 0x06492EEA09D1921CULL;
    case 6:
        return 0xFE1DEB1CB129A73EULL;
    case 7:
        return 0xE88235F52EBB4484ULL;
    case 8:
        return 0xE99C7026B45F7E41ULL;
    case 9:
        return 0x3991D639835339F4ULL;
    case 10:
        return 0x9C845F8BBDF9283BULL;
    case 11:
        return 0x1FF897FFDE05980FULL;
    case 12:
        return 0xEF2F118B5A0A6D1FULL;
    case 13:
        return 0x6D367ECF27CB09B7ULL;
    case 14:
        return 0x4F463F669E5FEA2DULL;
    case 15:
        return 0x7527BAC7EBE5F17BULL;
    case 16:
        return 0x3D0739F78A5292EAULL;
    case 17:
        return 0x6BFB5FB11F8D5D08ULL;
    case 18:
        return 0x56033046FC7B6BABULL;
    case 19:
        return 0xF0CFBC209AF4361DULL;
    case 20:
        return 0xA9E391615EE61B08ULL;
    default:
        return 0;
        }
    }

// 64 bits of the 256-bit p[] starting at bit pos (0 the lowest)
static uint64_t bitsAt(const uint64_t *p, int pos)
    {
    int limb = pos >> 6, sh = pos & 63;
    uint64_t v = p[limb] >> sh;
    if (limb < 3) // p[limb + 1] << (64 - sh) in two steps, as in remPio2
        v |= (p[limb + 1] << (63 - sh)) << 1;
    return v;
    }

// x = n * pi/2 + (y0 + y1), |y0 + y1| <= pi/4; returns n mod 4
static int remPio2(double x, double *y0, double *y1)
    {
    double a = x < 0.0 ? -x : x;
    if (a <= 0.78539816339744830962)
        {
        *y0 = x;
        *y1 = 0.0;
        return 0;
        }
    // a = m * 2^e, m a 53-bit integer
    uint64_t b = asBits(a);
    int e = (int)((b >> 52) & 0x7FF) - 1075;
    uint64_t m = (b & 0x000FFFFFFFFFFFFFULL) | 0x0010000000000000ULL;
    // Bits of 2/pi from i0 (bit 1 is the first after the point): those
    // before it make m * 2/pi * 2^e a multiple of 4, which does not change
    // the angle. 192 of them, as w2:w1:w0.
    int i0 = e - 1 > 1 ? e - 1 : 1;
    int o = i0 - 1, k = o >> 6, sh = o & 63;
    uint64_t w[3];
    for (int j = 0; j < 3; j++)
        {
        uint64_t hi = twoOverPi(k + j), lo = twoOverPi(k + j + 1);
        // lo >> (64 - sh) taken in two steps: right for sh == 0 as well,
        // and not the funnel-shift idiom (shld, which the runtime's
        // assembler does not take)
        w[2 - j] = (hi << sh) | ((lo >> (63 - sh)) >> 1);
        }
    // p = m * w, 256 bits; x * 2/pi = p * 2^-f
    uint64_t p[4];
    unsigned __int128 t = (unsigned __int128)m * w[0];
    p[0] = (uint64_t)t;
    t = (unsigned __int128)m * w[1] + (uint64_t)(t >> 64);
    p[1] = (uint64_t)t;
    t = (unsigned __int128)m * w[2] + (uint64_t)(t >> 64);
    p[2] = (uint64_t)t;
    p[3] = (uint64_t)(t >> 64);
    int f = 191 - e + i0;
    int n = (int)(bitsAt(p, f) & 3);
    uint64_t fh = bitsAt(p, f - 64), fl = bitsAt(p, f - 128);
    // to the nearest quadrant: a fraction of a half or more counts as the
    // next quadrant less the rest
    int neg = 0;
    if (fh >> 63)
        {
        n = (n + 1) & 3;
        neg = 1;
        fh = ~fh;
        fl = ~fl;
        if (++fl == 0)
            fh++;
        }
    // the fraction fh:fl / 2^128 as hi + lo
    double c0 = (double)(int64_t)(fh >> 32) * 2.3283064365386963e-10;        // 2^-32
    double c1 = (double)(int64_t)(fh & 0xFFFFFFFFULL) * 5.4210108624275222e-20; // 2^-64
    double c2 = (double)(int64_t)(fl >> 11) * 6.0185310762101121e-36;          // 2^-117
    double hi = c0 + c1;
    double lo = ((c0 - hi) + c1) + c2;
    // times pi/2, as a double-double
    double ph, pl;
    twoProd(hi, PIO2_HI, &ph, &pl);
    double tl = pl + (hi * PIO2_LO + lo * PIO2_HI);
    double r = ph + tl;
    double rr = (ph - r) + tl;
    if (neg)
        {
        r = -r;
        rr = -rr;
        }
    if (x < 0.0)
        {
        r = -r;
        rr = -rr;
        n = (4 - n) & 3;
        }
    *y0 = r;
    *y1 = rr;
    return n;
    }

// sin(x + y) and cos(x + y) for |x + y| <= pi/4, y a tail far below x; each
// also gives, through *lo, the rounding of its last addition, for tan
static double kSinLo(double x, double y, double *lo)
    {
    double z = x * x, v = z * x;
    double r = 8.33333333332248946124e-03 + z * (-1.98412698298579493134e-04 +
               z * (2.75573137070700676789e-06 + z * (-2.50507602534068634195e-08 +
               z * 1.58969099521155010221e-10)));
    double t = (z * (0.5 * y - v * r) - y) - v * -1.66666666666666324348e-01;
    double s = x - t;
    *lo = (x - s) - t;
    return s;
    }
static double kCosLo(double x, double y, double *lo)
    {
    double z = x * x;
    double r = z * (4.16666666666666019037e-02 + z * (-1.38888888888741095749e-03 +
               z * (2.48015872894767294178e-05 + z * (-2.75573143513906633035e-07 +
               z * (2.08757232129817482790e-09 + z * -1.13596475577881948265e-11)))));
    double hz = 0.5 * z, w = 1.0 - hz;
    double u = ((1.0 - w) - hz) + (z * r - x * y);
    double c = w + u;
    *lo = (w - c) + u;
    return c;
    }
static double kSin(double x, double y)
    {
    double lo;
    return kSinLo(x, y, &lo);
    }
static double kCos(double x, double y)
    {
    double lo;
    return kCosLo(x, y, &lo);
    }

double sin(double x)
    {
    if (x != x || x - x != 0.0)
        return x - x; // NaN, and NaN for +-inf
    if (x < 3.7252902984e-09 && x > -3.7252902984e-09)
        return x; // sin(x) rounds to x, -0 kept
    double y0, y1;
    switch (remPio2(x, &y0, &y1))
        {
    case 0:
        return kSin(y0, y1);
    case 1:
        return kCos(y0, y1);
    case 2:
        return -kSin(y0, y1);
    default:
        return -kCos(y0, y1);
        }
    }
double cos(double x)
    {
    if (x != x || x - x != 0.0)
        return x - x;
    double y0, y1;
    switch (remPio2(x, &y0, &y1))
        {
    case 0:
        return kCos(y0, y1);
    case 1:
        return -kSin(y0, y1);
    case 2:
        return -kCos(y0, y1);
    default:
        return kSin(y0, y1);
        }
    }
// tan from the same reduction: sin/cos of the reduced angle, or -cos/sin an
// odd quadrant away, divided with the tails the kernels give. No double is a
// pole of tan.
double tan(double x)
    {
    if (x != x || x - x != 0.0)
        return x - x;
    if (x < 3.7252902984e-09 && x > -3.7252902984e-09)
        return x;
    double y0, y1;
    int n = remPio2(x, &y0, &y1);
    double sl, cl;
    double sh = kSinLo(y0, y1, &sl), ch = kCosLo(y0, y1, &cl);
    // a / b for a = ah + al, b = bh + bl, the quotient corrected for the
    // roundings of a, of b and of itself
    double ah = sh, al = sl, bh = ch, bl = cl;
    if (n & 1)
        {
        ah = -ch;
        al = -cl;
        bh = sh;
        bl = sl;
        }
    double q = ah / bh, ph, pl;
    twoProd(q, bh, &ph, &pl);
    return q + (((ah - ph) - pl) + al - q * bl) / bh;
    }

// ── atan ───────────────────────────────────────────────────────────────────
// atan: reduced by the argument's size to |t| < 7/16, around atan(1/2),
// atan(1), atan(3/2) or pi/2 - atan(1/x), each stored as a high and a low
// part; then a minimax polynomial in t^2, split into odd and even powers of
// t^4 (the classic four-interval scheme). Within 1 ulp. The constants are
// chosen by branch, not read from a table: this file is built -fno-pic and
// linked into position-independent programs, where a table indexed by a
// register would need an absolute address.
double atan(double x)
    {
    if (x != x)
        return x;
    int neg = x < 0.0; // a -0 is returned as itself below
    double t = neg ? -x : x;
    int reduced = 1;
    double hi = 0.0, lo = 0.0;
    if (t < 0.4375)
        {
        if (t < 1.0e-9)
            return x; // atan(x) rounds to x, -0 kept
        reduced = 0;
        }
    else if (t < 0.6875) // around atan(1/2)
        {
        hi = 4.63647609000806093515e-01;
        lo = 2.26987774529616870924e-17;
        t = (2.0 * t - 1.0) / (2.0 + t);
        }
    else if (t < 1.1875) // around atan(1)
        {
        hi = 7.85398163397448278999e-01;
        lo = 3.06161699786838301793e-17;
        t = (t - 1.0) / (t + 1.0);
        }
    else if (t < 2.4375) // around atan(3/2)
        {
        hi = 9.82793723247329054082e-01;
        lo = 1.39033110312309984516e-17;
        t = (t - 1.5) / (1.0 + 1.5 * t);
        }
    else // pi/2 - atan(1/t)
        {
        hi = 1.57079632679489655800e+00;
        lo = 6.12323399573676603587e-17;
        t = -1.0 / t; // -0 for an infinite t: the result is then hi + lo
        }
    double z = t * t, w = z * z;
    double s1 = z * (3.33333333333329318027e-01 + w * (1.42857142725034663711e-01 +
                w * (9.09088713343650656196e-02 + w * (6.66107313738753120669e-02 +
                w * (4.97687799461593236017e-02 + w * 1.62858201153657823623e-02)))));
    double s2 = w * (-1.99999999998764832476e-01 + w * (-1.11111104054623557880e-01 +
                w * (-7.69187620504482999495e-02 + w * (-5.83357013379057348645e-02 +
                w * -3.65315727442169155270e-02))));
    double r;
    if (!reduced)
        r = t - t * (s1 + s2);
    else
        r = hi - ((t * (s1 + s2) - lo) - t);
    return neg ? -r : r;
    }

// ── log ────────────────────────────────────────────────────────────────────
// x = 2^k * m with m in [sqrt(2)/2, sqrt(2)); with f = m - 1 and
// s = f / (2 + f), log(m) = f - f^2/2 + s(f^2/2 + R(s^2)), R a minimax
// polynomial, and k ln 2 added in two parts. Within 1 ulp. logParts gives
// log(m) as hi + lo (hi with its low 32 bits clear, so hi times a constant's
// high part is exact) for log2 and log10.
static int64_t logSplit(double x, double *f)
    {
    uint64_t b = asBits(x);
    int64_t k = (int64_t)((b >> 52) & 0x7FF) - 1023;
    if (k == -1023) // subnormal: scale up and correct
        {
        b = asBits(x * 18014398509481984.0); // 2^54
        k = (int64_t)((b >> 52) & 0x7FF) - 1023 - 54;
        }
    double m = asDouble((b & 0x000FFFFFFFFFFFFFULL) | 0x3FF0000000000000ULL);
    if (m > 1.41421356237309504880)
        {
        m *= 0.5;
        k += 1;
        }
    *f = m - 1.0;
    return k;
    }
static double logR(double f, double *hfsq, double *s)
    {
    *hfsq = 0.5 * f * f;
    *s = f / (2.0 + f);
    double z = *s * *s, w = z * z;
    double t1 = w * (3.999999999940941908e-01 + w * (2.222219843214978396e-01 + w * 1.531383769920937332e-01));
    double t2 = z * (6.666666666666735130e-01 + w * (2.857142874366239149e-01 +
                w * (1.818357216161805012e-01 + w * 1.479819860511658591e-01)));
    return t1 + t2;
    }
double log(double x)
    {
    if (x != x)
        return x;
    if (x < 0.0)
        return asDouble(0x7FF8000000000000ULL); // NaN
    if (x == 0.0)
        return asDouble(0xFFF0000000000000ULL); // -inf
    if (x > 1.79769313486231570815e+308)
        return x; // +inf
    double f, hfsq, sv;
    int64_t k = logSplit(x, &f);
    double R = logR(f, &hfsq, &sv);
    double dk = (double)k;
    return dk * LN2_HI - ((hfsq - (sv * (hfsq + R) + dk * LN2_LO)) - f);
    }
static int64_t logParts(double x, double *hi, double *lo)
    {
    double f, hfsq, sv;
    int64_t k = logSplit(x, &f);
    double R = logR(f, &hfsq, &sv);
    double h = asDouble(asBits(f - hfsq) & 0xFFFFFFFF00000000ULL);
    *hi = h;
    *lo = (f - h) - hfsq + sv * (hfsq + R);
    return k;
    }

// ── exp ────────────────────────────────────────────────────────────────────
// exp(x) = 2^k * exp(r), k = round(x/ln2), |r| <= ln2/2.
//
// The series runs to r^13: at |r| = ln2/2 the first term left out, r^14/14!,
// is 4e-18 of the result. It stopped at r^9, where the term left out is 7e-12,
// and that was the library's whole error (bug 586).
//
// 2^k is built in the exponent field, in two halves: k reaches 1024 just below
// the overflow threshold and -1075 at the bottom of the subnormals, outside
// what one exponent field holds, while each half stays a normal number.
double exp(double x)
    {
    if (x != x)
        return x;
    if (x > 709.782712893384)
        return asDouble(0x7FF0000000000000ULL); // overflow -> +inf
    if (x < -745.1332191019412)
        return 0.0; // underflow
    double kd = xfloor(x * INV_LN2 + 0.5);
    double r = (x - kd * LN2_HI) - kd * LN2_LO;
    double p = 1.0 + r * (1.0 + r * (1.0 / 2.0 + r * (1.0 / 6.0 + r * (1.0 / 24.0 +
               r * (1.0 / 120.0 + r * (1.0 / 720.0 + r * (1.0 / 5040.0 +
               r * (1.0 / 40320.0 + r * (1.0 / 362880.0 + r * (1.0 / 3628800.0 +
               r * (1.0 / 39916800.0 + r * (1.0 / 479001600.0 +
               r * (1.0 / 6227020800.0)))))))))))));
    int64_t k = (int64_t)kd;
    int64_t k1 = k / 2, k2 = k - k1;
    return p * asDouble((uint64_t)(k1 + 1023) << 52) * asDouble((uint64_t)(k2 + 1023) << 52);
    }

// ── pow ────────────────────────────────────────────────────────────────────
double pow(double a, double b)
    {
    if (b == 0.0)
        return 1.0;
    if (a == 0.0)
        return (b > 0.0) ? 0.0 : asDouble(0x7FF0000000000000ULL);
    if (a > 0.0)
        return exp(b * log(a));
    // Negative base: only an integral exponent has a real result, and its sign
    // is the parity of that integer.
    double bi = xfloor(b);
    if (bi != b)
        return asDouble(0x7FF8000000000000ULL); // NaN
    double m = exp(b * log(-a));
    return (((int64_t)bi) & 1) ? -m : m;
    }

// ── the rest of Math (#1469) ───────────────────────────────────────────────
// Each with the IEEE 754 / C Annex F special cases written out, so a caller
// can tell a gap from a value: NaN in gives NaN out unless said otherwise.
// Static, reached only through their _xm_ names: this file is linked into
// C programs too, whose floor, round, hypot and the rest stay the C
// library's.
static double fabsd(double x)
    {
    return asDouble(asBits(x) & 0x7FFFFFFFFFFFFFFFULL);
    }
static double copysignd(double x, double s)
    {
    return asDouble((asBits(x) & 0x7FFFFFFFFFFFFFFFULL) | (asBits(s) & 0x8000000000000000ULL));
    }
static int isinfd(double x)
    {
    return (asBits(x) & 0x7FFFFFFFFFFFFFFFULL) == 0x7FF0000000000000ULL;
    }
#define NAN_D asDouble(0x7FF8000000000000ULL)
#define INF_D asDouble(0x7FF0000000000000ULL)
#define PI_HI 3.14159265358979311600e+00  // 0x400921FB54442D18
#define PI_LO 1.22464679914735317720e-16  // pi - PI_HI

// exp(x) - 1 without the cancellation near 0: below |x| = 1 the Taylor
// series to x^22 by Horner's rule, the leading x added last so that its
// rounding is the only one of size (the term left out, x^23/23!, is under
// 4e-23 of the result).
static double expm1d(double x)
    {
    if (x > -1.0 && x < 1.0)
        {
        // to 1/2!: x + x^2 (1/2 + x/6 + ...), each 1/n! rounded once
        double p = 1.0 / 1124000727777607680000.0; // 1/22!
        p = 1.0 / 51090942171709440000.0 + x * p;
        p = 1.0 / 2432902008176640000.0 + x * p;
        p = 1.0 / 121645100408832000.0 + x * p;
        p = 1.0 / 6402373705728000.0 + x * p;
        p = 1.0 / 355687428096000.0 + x * p;
        p = 1.0 / 20922789888000.0 + x * p;
        p = 1.0 / 1307674368000.0 + x * p;
        p = 1.0 / 87178291200.0 + x * p;
        p = 1.0 / 6227020800.0 + x * p;
        p = 1.0 / 479001600.0 + x * p;
        p = 1.0 / 39916800.0 + x * p;
        p = 1.0 / 3628800.0 + x * p;
        p = 1.0 / 362880.0 + x * p;
        p = 1.0 / 40320.0 + x * p;
        p = 1.0 / 5040.0 + x * p;
        p = 1.0 / 720.0 + x * p;
        p = 1.0 / 120.0 + x * p;
        p = 1.0 / 24.0 + x * p;
        p = 1.0 / 6.0 + x * p;
        p = 1.0 / 2.0 + x * p;
        return x + x * (x * p);
        }
    return exp(x) - 1.0;
    }

// atan2(y, x): the angle of (x, y), in (-pi, pi]. atan2(+-0, -0) is +-pi,
// atan2(+-0, +0) +-0, atan2(+-inf, +-inf) +-pi/4 or +-3pi/4.
static double m_atan2(double y, double x)
    {
    if (x != x || y != y)
        return NAN_D;
    if (y == 0.0)
        {
        if (x < 0.0 || (x == 0.0 && 1.0 / x < 0.0)) // x negative, or -0
            return copysignd(PI_HI, y);
        return y; // +-0
        }
    if (x == 0.0)
        return copysignd(HALF_PI, y);
    if (isinfd(x) && isinfd(y))
        {
        // +-pi/4 or +-3pi/4: the same angle as (+-1, +-1), through the
        // general path below (choosing between two constants here would
        // make a table needing an absolute address)
        x = copysignd(1.0, x);
        y = copysignd(1.0, y);
        }
    else if (isinfd(x))
        return x > 0.0 ? copysignd(0.0, y) : copysignd(PI_HI, y);
    if (isinfd(y))
        return copysignd(HALF_PI, y);
    // atan(|y/x|), corrected for the quotient's rounding: q + dq is y/x to
    // twice the precision, and atan(q + dq) = atan(q) + dq / (1 + q^2)
    double ay = fabsd(y), ax = fabsd(x), q = ay / ax, a;
    if (q > 1.0e-300 && q < 1.0e300 && ax < 1.0e300 && ax > 1.0e-290)
        {
        double ph, pl;
        twoProd(q, ax, &ph, &pl);
        double dq = ((ay - ph) - pl) / ax;
        a = atan(q) + dq / (1.0 + q * q);
        }
    else
        a = atan(q);
    if (x < 0.0)
        a = (PI_HI - a) + PI_LO;
    return copysignd(a, y);
    }

// asin and acos: below |x| = 0.5 a rational approximation R(x^2) to
// (asin(x) - x) / x^3; above it the half-angle forms in z = (1 - |x|) / 2,
// asin(x) = pi/2 - 2 asin(sqrt(z)), with sqrt(z) split so that its high part
// squares exactly. Within 1 ulp.
static double asinR(double t)
    {
    double p = t * (1.66666666666666657415e-01 + t * (-3.25565818622400915405e-01 +
               t * (2.01212532134862925881e-01 + t * (-4.00555345006794114027e-02 +
               t * (7.91534994289814532176e-04 + t * 3.47933107596021167570e-05)))));
    double q = 1.0 + t * (-2.40339491173441421878e+00 + t * (2.02094576023350569471e+00 +
               t * (-6.88283971605453293030e-01 + t * 7.70381505559019352791e-02)));
    return p / q;
    }
#define PIO4_HI 7.85398163397448278999e-01
static double m_asin(double x)
    {
    if (x != x || x > 1.0 || x < -1.0)
        return NAN_D;
    double a = fabsd(x);
    if (a < 0.5)
        {
        if (a < 1.0e-9)
            return x; // +-0 and the tiny, exactly
        return x + x * asinR(x * x);
        }
    double z = (1.0 - a) * 0.5, sq = sqrt(z), r = asinR(z), t;
    if (a >= 0.975)
        t = PIO2_HI - (2.0 * (sq + sq * r) - PIO2_LO);
    else
        {
        double w = asDouble(asBits(sq) & 0xFFFFFFFF00000000ULL);
        double c = (z - w * w) / (sq + w);
        double p = 2.0 * sq * r - (PIO2_LO - 2.0 * c);
        double q = PIO4_HI - 2.0 * w;
        t = PIO4_HI - (p - q);
        }
    return copysignd(t, x);
    }
static double m_acos(double x)
    {
    if (x != x || x > 1.0 || x < -1.0)
        return NAN_D;
    if (fabsd(x) < 0.5)
        return PIO2_HI - (x - (PIO2_LO - x * asinR(x * x)));
    if (x < 0.0)
        {
        double z = (1.0 + x) * 0.5, sq = sqrt(z);
        double w = asinR(z) * sq - PIO2_LO;
        return PI_HI - 2.0 * (sq + w);
        }
    if (x == 1.0)
        return 0.0;
    double z = (1.0 - x) * 0.5, sq = sqrt(z);
    double w = asDouble(asBits(sq) & 0xFFFFFFFF00000000ULL);
    double c = (z - w * w) / (sq + w);
    return 2.0 * (w + (asinR(z) * sq + c));
    }

// sinh, cosh and tanh from exp and expm1; past 709.78 exp(|x|/2) squared, so
// sinh and cosh stay finite as long as the result does.
static double m_sinh(double x)
    {
    if (x != x || x == 0.0 || isinfd(x))
        return x; // NaN, +-0, +-inf
    double a = fabsd(x), r;
    if (a < 1.0)
        {
        // x + x^3/3! + ... + x^21/21!, by Horner's rule in x^2; the term
        // left out, x^23/23!, is under 4e-23 of the result
        double z = a * a, p = 1.0 / 51090942171709440000.0; // 1/21!
        p = 1.0 / 121645100408832000.0 + z * p;
        p = 1.0 / 355687428096000.0 + z * p;
        p = 1.0 / 1307674368000.0 + z * p;
        p = 1.0 / 6227020800.0 + z * p;
        p = 1.0 / 39916800.0 + z * p;
        p = 1.0 / 362880.0 + z * p;
        p = 1.0 / 5040.0 + z * p;
        p = 1.0 / 120.0 + z * p;
        p = 1.0 / 6.0 + z * p;
        r = a + a * z * p;
        }
    else if (a < 22.0)
        {
        double e = exp(a);
        r = 0.5 * (e - 1.0 / e);
        }
    else if (a < 709.0)
        r = 0.5 * exp(a);
    else
        {
        double h = exp(0.5 * a);
        r = (0.5 * h) * h;
        }
    return copysignd(r, x);
    }
static double m_cosh(double x)
    {
    if (x != x)
        return x;
    double a = fabsd(x);
    if (isinfd(a))
        return a;
    if (a < 22.0)
        {
        double e = exp(a);
        return 0.5 * (e + 1.0 / e);
        }
    if (a < 709.0)
        return 0.5 * exp(a);
    double h = exp(0.5 * a);
    return (0.5 * h) * h;
    }
static double m_tanh(double x)
    {
    if (x != x || x == 0.0)
        return x; // NaN, +-0
    double a = fabsd(x), r;
    if (a > 22.0)
        r = 1.0; // includes +-inf
    else
        {
        // e / (e + 2), the quotient corrected for its own rounding and for
        // that of e + 2
        double e = expm1d(2.0 * a), d = e + 2.0;
        double dlo = e > 2.0 ? (e - d) + 2.0 : (2.0 - d) + e;
        double qq = e / d, ph, pl;
        twoProd(qq, d, &ph, &pl);
        r = qq + (((e - ph) - pl) - qq * dlo) / d;
        }
    return copysignd(r, x);
    }

// log2 and log10: k plus log(m) times 1/ln 2 or log10(2) times k plus
// log(m) times 1/ln 10, each constant in a high and a low part, so log2 of a
// power of two is exact and the result is within about 1 ulp. Of 0 they give
// -inf, of a negative NaN, of +inf +inf.
static int logSpecial(double x, double *r)
    {
    if (x != x)
        *r = x;
    else if (x < 0.0)
        *r = NAN_D;
    else if (x == 0.0)
        *r = asDouble(0xFFF0000000000000ULL);
    else if (isinfd(x))
        *r = x;
    else
        return 0;
    return 1;
    }
static double m_log2(double x)
    {
    double r, hi, lo;
    if (logSpecial(x, &r))
        return r;
    double y = (double)logParts(x, &hi, &lo);
    double vhi = hi * 1.44269504072144627571e+00;
    double vlo = (lo + hi) * 1.67517131648865118353e-10 + lo * 1.44269504072144627571e+00;
    double w = y + vhi;
    vlo += (y - w) + vhi;
    return vlo + w;
    }
static double m_log10(double x)
    {
    double r, hi, lo;
    if (logSpecial(x, &r))
        return r;
    double y = (double)logParts(x, &hi, &lo);
    double y2 = y * 3.01029995663611771306e-01;
    double vhi = hi * 4.34294481878168880939e-01;
    double vlo = y * 3.69423907715893078616e-13 + (lo + hi) * 2.50829467116452752298e-11 +
                 lo * 4.34294481878168880939e-01;
    double w = y2 + vhi;
    vlo += (y2 - w) + vhi;
    return vlo + w;
    }

// hypot: +inf when either is infinite, even beside a NaN. Scaled by 2^600
// when large or small, so it overflows only when the result does; a^2 + b^2
// formed exactly as a double-double (Dekker's products), then sqrt and one
// correction step from the exact residual. Within 1 ulp.
static double m_hypot(double x, double y)
    {
    if (isinfd(x) || isinfd(y))
        return INF_D;
    if (x != x || y != y)
        return NAN_D;
    double a = fabsd(x), b = fabsd(y);
    if (a < b)
        {
        double t = a;
        a = b;
        b = t;
        }
    if (b == 0.0 || b < a * 5.5511151231257827e-17) // b/a < 2^-54: rounds to a
        return a;
    double sc = 1.0;
    if (a > 3.2733906078961419e+150) // 2^500
        {
        a *= asDouble((uint64_t)(1023 - 600) << 52);
        b *= asDouble((uint64_t)(1023 - 600) << 52);
        sc = asDouble((uint64_t)(1023 + 600) << 52);
        }
    else if (a < 3.0549363634996047e-151) // 2^-500
        {
        a *= asDouble((uint64_t)(1023 + 600) << 52);
        b *= asDouble((uint64_t)(1023 + 600) << 52);
        sc = asDouble((uint64_t)(1023 - 600) << 52);
        }
    double ah, al, bh, bl;
    twoProd(a, a, &ah, &al);
    twoProd(b, b, &bh, &bl);
    double s = ah + bh;
    double slo = (ah - s) + bh + al + bl;
    double h = sqrt(s);
    double hh, hl;
    twoProd(h, h, &hh, &hl);
    h += (((s - hh) - hl) + slo) / (2.0 * h);
    return h * sc;
    }

// cbrt: into [2^-300, 2^300] by steps of 2^297 (exact, and the cube of
// 2^99), a guess from the exponent, Newton's steps, then a last correction
// from a / y^2, which settles the result's last bit. The sign kept.
static double m_cbrt(double x)
    {
    if (x != x || x == 0.0 || isinfd(x))
        return x;
    double a = fabsd(x), scale = 1.0;
    double p297 = asDouble((uint64_t)(1023 + 297) << 52), m297 = asDouble((uint64_t)(1023 - 297) << 52);
    double p99 = asDouble((uint64_t)(1023 + 99) << 52), m99 = asDouble((uint64_t)(1023 - 99) << 52);
    while (a < m297)
        {
        a *= p297;
        scale *= m99;
        }
    while (a > p297)
        {
        a *= m297;
        scale *= p99;
        }
    int64_t e = (int64_t)((asBits(a) >> 52) & 0x7FF) - 1023;
    double y = asDouble((uint64_t)((e - 2) / 3 + 1024) << 52); // within a factor of 2
    for (int i = 0; i < 10; i++)
        y = y - (y * y * y - a) / (3.0 * y * y);
    y = y + (a / (y * y) - y) / 3.0;
    return copysignd(y * scale, x);
    }

// trunc, floor, ceil and round on the bits: past 2^52 every double is an
// integer already; -0 stays -0, and a negative fraction rounds to -0.
static double m_trunc(double x)
    {
    if (x != x || fabsd(x) >= 4503599627370496.0)
        return x;
    double t = (double)(int64_t)x;
    return t == 0.0 ? x * 0.0 : t; // a zero result keeps x's sign
    }
static double m_floor(double x)
    {
    double t = m_trunc(x);
    return t > x ? t - 1.0 : t;
    }
static double m_ceil(double x)
    {
    double t = m_trunc(x);
    return t < x ? t + 1.0 : t;
    }
// halfway cases away from zero
static double m_round(double x)
    {
    double t = m_trunc(x), d = x - t; // exact below 2^52
    if (d >= 0.5)
        return t + 1.0;
    if (d <= -0.5)
        return t - 1.0;
    return t; // -0 from trunc kept
    }

// fmod(x, y): x - n*y for the n that truncates x/y, exactly, by long
// division of the significands as integers, one bit per step. The sign is
// x's; fmod(+-0, y) is +-0, fmod(x, +-inf) is x, an infinite x or y == 0 NaN.
static uint64_t sigOf(uint64_t bits, int64_t *e)
    {
    uint64_t m = bits & 0x000FFFFFFFFFFFFFULL;
    *e = (int64_t)((bits >> 52) & 0x7FF);
    if (*e)
        return m | 0x0010000000000000ULL;
    *e = 1;
    while (m < 0x0010000000000000ULL)
        {
        m <<= 1;
        *e -= 1;
        }
    return m;
    }
static double m_fmod(double x, double y)
    {
    if (x != x || y != y || isinfd(x) || y == 0.0)
        return NAN_D;
    if (isinfd(y) || x == 0.0)
        return x;
    int xneg = x < 0.0; // x is not zero here
    int64_t ex, ey;
    uint64_t mx = sigOf(asBits(x) & 0x7FFFFFFFFFFFFFFFULL, &ex);
    uint64_t my = sigOf(asBits(y) & 0x7FFFFFFFFFFFFFFFULL, &ey);
    if (ex < ey || (ex == ey && mx < my))
        return x;
    for (; ex > ey; ex--)
        {
        if (mx >= my)
            mx -= my;
        mx <<= 1;
        }
    if (mx >= my)
        mx -= my;
    if (mx == 0)
        return x * 0.0; // a zero with x's sign
    while (mx < 0x0010000000000000ULL)
        {
        mx <<= 1;
        ey--;
        }
    uint64_t r;
    if (ey >= 1)
        r = ((uint64_t)ey << 52) | (mx & 0x000FFFFFFFFFFFFFULL);
    else
        r = mx >> (1 - ey);
    return xneg ? -asDouble(r) : asDouble(r);
    }

static float m_asinf(float x)
    {
    return (float)m_asin((double)x);
    }
static float m_acosf(float x)
    {
    return (float)m_acos((double)x);
    }
static float m_atan2f(float y, float x)
    {
    return (float)m_atan2((double)y, (double)x);
    }
static float m_sinhf(float x)
    {
    return (float)m_sinh((double)x);
    }
static float m_coshf(float x)
    {
    return (float)m_cosh((double)x);
    }
static float m_tanhf(float x)
    {
    return (float)m_tanh((double)x);
    }
static float m_log10f(float x)
    {
    return (float)m_log10((double)x);
    }
static float m_log2f(float x)
    {
    return (float)m_log2((double)x);
    }
static float m_hypotf(float x, float y)
    {
    return (float)m_hypot((double)x, (double)y);
    }
static float m_cbrtf(float x)
    {
    return (float)m_cbrt((double)x);
    }
static float m_floorf(float x)
    {
    return (float)m_floor((double)x);
    }
static float m_ceilf(float x)
    {
    return (float)m_ceil((double)x);
    }
static float m_roundf(float x)
    {
    return (float)m_round((double)x);
    }
static float m_truncf(float x)
    {
    return (float)m_trunc((double)x);
    }
static float m_fmodf(float x, float y)
    {
    return (float)m_fmod((double)x, (double)y);
    }

// ── float wrappers ─────────────────────────────────────────────────────────
// Computed in double and rounded once, which is at least as accurate as a
// dedicated float implementation would be.
float sinf(float x)
    {
    return (float)sin((double)x);
    }
float cosf(float x)
    {
    return (float)cos((double)x);
    }
float tanf(float x)
    {
    return (float)tan((double)x);
    }
float atanf(float x)
    {
    return (float)atan((double)x);
    }
float logf(float x)
    {
    return (float)log((double)x);
    }
float expf(float x)
    {
    return (float)exp((double)x);
    }
float powf(float a, float b)
    {
    return (float)pow((double)a, (double)b);
    }

// ── the _xm_* aliases the other backends' runtimes export ──────────────────
float _xm_sqrtf(float x)
    {
    return sqrtf(x);
    }
double _xm_sqrt(double x)
    {
    return sqrt(x);
    }
float _xm_sinf(float x)
    {
    return sinf(x);
    }
double _xm_sin(double x)
    {
    return sin(x);
    }
float _xm_cosf(float x)
    {
    return cosf(x);
    }
double _xm_cos(double x)
    {
    return cos(x);
    }
float _xm_tanf(float x)
    {
    return tanf(x);
    }
double _xm_tan(double x)
    {
    return tan(x);
    }
float _xm_atanf(float x)
    {
    return atanf(x);
    }
double _xm_atan(double x)
    {
    return atan(x);
    }
float _xm_lnf(float x)
    {
    return logf(x);
    }
double _xm_ln(double x)
    {
    return log(x);
    }
float _xm_expf(float x)
    {
    return expf(x);
    }
double _xm_exp(double x)
    {
    return exp(x);
    }
float _xm_powf(float a, float b)
    {
    return powf(a, b);
    }
double _xm_pow(double a, double b)
    {
    return pow(a, b);
    }
float _xm_asinf(float x)
    {
    return m_asinf(x);
    }
double _xm_asin(double x)
    {
    return m_asin(x);
    }
float _xm_acosf(float x)
    {
    return m_acosf(x);
    }
double _xm_acos(double x)
    {
    return m_acos(x);
    }
float _xm_atan2f(float a, float b)
    {
    return m_atan2f(a, b);
    }
double _xm_atan2(double a, double b)
    {
    return m_atan2(a, b);
    }
float _xm_sinhf(float x)
    {
    return m_sinhf(x);
    }
double _xm_sinh(double x)
    {
    return m_sinh(x);
    }
float _xm_coshf(float x)
    {
    return m_coshf(x);
    }
double _xm_cosh(double x)
    {
    return m_cosh(x);
    }
float _xm_tanhf(float x)
    {
    return m_tanhf(x);
    }
double _xm_tanh(double x)
    {
    return m_tanh(x);
    }
float _xm_log10f(float x)
    {
    return m_log10f(x);
    }
double _xm_log10(double x)
    {
    return m_log10(x);
    }
float _xm_log2f(float x)
    {
    return m_log2f(x);
    }
double _xm_log2(double x)
    {
    return m_log2(x);
    }
float _xm_hypotf(float a, float b)
    {
    return m_hypotf(a, b);
    }
double _xm_hypot(double a, double b)
    {
    return m_hypot(a, b);
    }
float _xm_cbrtf(float x)
    {
    return m_cbrtf(x);
    }
double _xm_cbrt(double x)
    {
    return m_cbrt(x);
    }
float _xm_floorf(float x)
    {
    return m_floorf(x);
    }
double _xm_floor(double x)
    {
    return m_floor(x);
    }
float _xm_ceilf(float x)
    {
    return m_ceilf(x);
    }
double _xm_ceil(double x)
    {
    return m_ceil(x);
    }
float _xm_roundf(float x)
    {
    return m_roundf(x);
    }
double _xm_round(double x)
    {
    return m_round(x);
    }
float _xm_truncf(float x)
    {
    return m_truncf(x);
    }
double _xm_trunc(double x)
    {
    return m_trunc(x);
    }
float _xm_fmodf(float a, float b)
    {
    return m_fmodf(a, b);
    }
double _xm_fmod(double a, double b)
    {
    return m_fmod(a, b);
    }
