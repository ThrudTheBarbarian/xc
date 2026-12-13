// xcc runtime library.
//
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
//
// This file is part of the xcc runtime library: the code that is combined
// with a program when xcc compiles it. It is free software; you can
// redistribute it and/or modify it under the terms of the GNU General Public
// License as published by the Free Software Foundation, either version 3 of
// the License, or (at your option) any later version.
//
// Under Section 7 of GPL version 3, you are granted additional permissions
// described in the GCC Runtime Library Exception, version 3.1, as published
// by the Free Software Foundation -- see COPYING.RUNTIME in this directory's
// parent.
//
// The effect of that exception is the point: a program compiled by xcc
// contains parts of this file, and the exception is what leaves that program
// under whatever licence its author chooses, including a proprietary one.
//
// This file is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE.

// Math.xc — Atari ST/TT (m68k) math + PRNG.
// ==============================================
//
// The Math resolved for the native arm64 backend (ahead of
// support/generic/lib on the include path), keyed by backend
// ARCHITECTURE like the arm64 Stdio.xc / Heap.xc.
//
// Same PUBLIC API and method signatures as support/6502/lib/Math.xc
// — the frontend (preproc / sema / overload resolution / lowering) is
// shared across both backends, so the signatures must match exactly
// for overload resolution to behave identically; only the bodies
// differ. The Atari version drives the 6502 5-byte-float runtime
// (fpSqrt, fpAdd, …) through inline asm; this port uses NO inline asm:
//
//   • PRNG (setSeed / step / rand*): a self-contained Marsaglia
//     xorshift32 in pure xtc (a real ST has no libc random()).
//   • Transcendentals (sqrt / sin / cos / tan / atan / ln / exp / pow):
//     thin wrappers over `_xm_*` helpers the m68k back end defines:
//     68881 instructions under -mhard-float, line-A math HLE stubs
//     without it.
//   • Constants: float / double literals (the Atari version's byte-list
//     {$..} encodings are 5-byte-Atari-format-specific and would not
//     decode on arm64's IEEE floats).
//
// abs() and the integer helpers are plain xtc arithmetic.

// ── libm wrappers, defined by the back end (no body here) ────────────
float _xm_sqrtf(float x);
double _xm_sqrt(double x);
float _xm_sinf(float x);
double _xm_sin(double x);
float _xm_cosf(float x);
double _xm_cos(double x);
float _xm_tanf(float x);
double _xm_tan(double x);
float _xm_atanf(float x);
double _xm_atan(double x);
float _xm_lnf(float x);
double _xm_ln(double x);
float _xm_expf(float x);
double _xm_exp(double x);
float _xm_powf(float a, float b);
double _xm_pow(double a, double b);

// ── self-contained PRNG ──────────────────────────────────────────────
// A real Atari ST has no libc random(), so the host libxt.a path used by the
// arm64 port isn't available — this target uses a Marsaglia xorshift32 in
// pure xtc. _draw() advances the 32-bit state; the integer overloads read the
// 16-bit seedLo/seedHi the way the original Atari code did.

class Math
    {
    u32 _state; // xorshift32 state (nonzero)
    u8 seedLo;
    u8 seedHi;

    void init(void)
        {
        // xorshift can't run from a 0 state
        if (_state == 0)
            {
            _state = 1;
            }
        }

    // ── Seed the PRNG ────────────────────────────────────────────────
    static void setSeed(u16 seed)
        {
        _state = (u32)seed;
        if (_state == 0)
            {
            _state = 1;
            }
        }

    // ── Advance the xorshift32 state and return it ───────────────────
    static u32 _draw(void)
        {
        u32 x = _state;
        if (x == 0)
            {
            x = 1;
            }
        x = x ^ (x << 13);
        x = x ^ (x >> 17);
        x = x ^ (x << 5);
        _state = x;
        return x;
        }

    // ── Advance the state; update seedLo/seedHi for the int overloads ─
    static void step(void)
        {
        u32 x = Math._draw();
        seedLo = (u8)(x & $FF);
        seedHi = (u8)((x >> 8) & $FF);
        }

    // ── rand (u8): 0..255 ────────────────────────────────────────────
    static u8 rand(void)
        {
        Math.step();
        return seedLo;
        }

    // ── rand (u16): 0..65535 ─────────────────────────────────────────
    static u16 rand(void)
        {
        Math.step();
        return (u16)seedLo + ((u16)seedHi << 8);
        }

    // ── rand (u8, bounded): 0..max inclusive ─────────────────────────
    static u8 rand(u8 max)
        {
        Math.step();
        u8 r = seedLo;
        if (max == $FF)
            {
            return r;
            }
        return r % (max + 1);
        }

    // ── rand (u8, range): lo..hi inclusive ───────────────────────────
    static u8 rand(u8 lo, u8 hi)
        {
        return lo + Math.rand(hi - lo);
        }

    // ── rand (u16, bounded): 0..max inclusive ────────────────────────
    static u16 rand(u16 max)
        {
        Math.step();
        u16 r = (u16)seedLo + ((u16)seedHi << 8);
        if (max == $FFFF)
            {
            return r;
            }
        return r % (max + 1);
        }

    // ── rand (u16, range): lo..hi inclusive ──────────────────────────
    static u16 rand(u16 lo, u16 hi)
        {
        return lo + Math.rand(hi - lo);
        }

    // ── rand (u32): 0..$FFFFFFFF ─────────────────────────────────────
    static u32 rand(void)
        {
        Math.step();
        u32 lo = (u32)seedLo + ((u32)seedHi << 8);
        Math.step();
        u32 hi = (u32)seedLo + ((u32)seedHi << 8);
        return lo + (hi << 16);
        }

    // ── rand (float): [0.5, 1.0) ─────────────────────────────────────
    // Matches the Atari version's range (exponent -1, random mantissa).
    static float rand(void)
        {
        // 0.5 + (draw31/2^31)*0.5, all f32 — exponent -1, random mantissa.
        u32 raw = Math._draw();
        i32 r = (i32)(raw >> 1); // [0, 2^31-1]
        return 0.5 + ((float)r / 2147483648.0) * 0.5;
        }

    // ── rand (double): [0.5, 1.0) ────────────────────────────────────
    static double rand(void)
        {
        u32 raw = Math._draw();
        i32 r = (i32)(raw >> 1); // [0, 2^31-1]
        return 0.5d + ((double)r / 2147483648.0d) * 0.5d;
        }

    // ── sqrt ─────────────────────────────────────────────────────────
    static float sqrt(float val)
        {
        return _xm_sqrtf(val);
        }
    static double sqrt(double val)
        {
        return _xm_sqrt(val);
        }

    // ── abs ──────────────────────────────────────────────────────────
    static float abs(float val)
        {
        if (val < 0.0)
            {
            return -val;
            }
        return val;
        }

    static i8 abs(i8 val)
        {
        if (val < (i8)0)
            {
            return -val;
            }
        return val;
        }

    static i16 abs(i16 val)
        {
        if (val < (i16)0)
            {
            return -val;
            }
        return val;
        }

    static i32 abs(i32 val)
        {
        if (val < (i32)0)
            {
            return -val;
            }
        return val;
        }

    static double abs(double val)
        {
        if (val < 0.0d)
            {
            return -val;
            }
        return val;
        }

    // ── ln / exp ─────────────────────────────────────────────────────
    static float ln(float val)
        {
        return _xm_lnf(val);
        }
    static float exp(float x)
        {
        return _xm_expf(x);
        }

    // ── pow (float) ──────────────────────────────────────────────────
    static float pow(float val, float power)
        {
        return _xm_powf(val, power);
        }
    static float pow(float val, i16 power)
        {
        return _xm_powf(val, (float)power);
        }

    // ── trig (float) ─────────────────────────────────────────────────
    static float sin(float angle)
        {
        return _xm_sinf(angle);
        }
    static float cos(float angle)
        {
        return _xm_cosf(angle);
        }
    static float tan(float angle)
        {
        return _xm_tanf(angle);
        }
    static float atan(float x)
        {
        return _xm_atanf(x);
        }

    // ── trig / transcendental (double) ───────────────────────────────
    static double sin(double angle)
        {
        return _xm_sin(angle);
        }
    static double cos(double angle)
        {
        return _xm_cos(angle);
        }
    static double tan(double angle)
        {
        return _xm_tan(angle);
        }
    static double atan(double x)
        {
        return _xm_atan(x);
        }
    static double ln(double val)
        {
        return _xm_ln(val);
        }
    static double exp(double x)
        {
        return _xm_exp(x);
        }

    // ── pow (double) ─────────────────────────────────────────────────
    static double pow(double val, double power)
        {
        return _xm_pow(val, power);
        }
    static double pow(double val, i16 power)
        {
        return _xm_pow(val, (double)power);
        }
    static double pow(double val, i32 power)
        {
        return _xm_pow(val, (double)power);
        }
    static double pow(double val, u32 power)
        {
        return _xm_pow(val, (double)power);
        }

    // ── the rest of Math (#1469) ─────────────────────────────────────
    // In xc, on top of this target's sqrt, atan, ln and exp, with IEEE 754 /
    // C Annex F values at the edges (the Math page lists them): NaN in gives
    // NaN out, and a value outside a function's domain gives NaN. trunc,
    // floor, ceil, round and fmod are exact; the others are as accurate as
    // the functions they are built on. The float forms round the double
    // result once.
    static double _nan(void)
        {
        double z = 0.0d;
        return z / z;
        }
    static double _inf(void)
        {
        double z = 0.0d;
        return 1.0d / z;
        }
    // x negative, or -0
    static bool _neg(double x)
        {
        if (x < 0.0d)
            return true;
        return x == 0.0d && 1.0d / x < 0.0d;
        }
    // |m| with s's sign
    static double _withSign(double m, double s)
        {
        if (_neg(m))
            m = m * -1.0d;
        if (_neg(s))
            return m * -1.0d;
        return m;
        }
    // |x|, +0 for -0
    static double _mag(double x)
        {
        if (_neg(x))
            return x * -1.0d;
        return x;
        }
    // exp(x) - 1, by its series below |x| = 1 (to x^22/22!)
    static double _expm1(double x)
        {
        if (x > -1.0d && x < 1.0d)
            {
            double p = 1.0d / 1124000727777607680000.0d;
            p = 1.0d / 51090942171709440000.0d + x * p;
            p = 1.0d / 2432902008176640000.0d + x * p;
            p = 1.0d / 121645100408832000.0d + x * p;
            p = 1.0d / 6402373705728000.0d + x * p;
            p = 1.0d / 355687428096000.0d + x * p;
            p = 1.0d / 20922789888000.0d + x * p;
            p = 1.0d / 1307674368000.0d + x * p;
            p = 1.0d / 87178291200.0d + x * p;
            p = 1.0d / 6227020800.0d + x * p;
            p = 1.0d / 479001600.0d + x * p;
            p = 1.0d / 39916800.0d + x * p;
            p = 1.0d / 3628800.0d + x * p;
            p = 1.0d / 362880.0d + x * p;
            p = 1.0d / 40320.0d + x * p;
            p = 1.0d / 5040.0d + x * p;
            p = 1.0d / 720.0d + x * p;
            p = 1.0d / 120.0d + x * p;
            p = 1.0d / 24.0d + x * p;
            p = 1.0d / 6.0d + x * p;
            p = 0.5d + x * p;
            return x + x * (x * p);
            }
        return exp(x) - 1.0d;
        }

    // integer part, toward zero; -0 and the sign of a zero result kept
    static double trunc(double x)
        {
        if (x != x || x >= 4503599627370496.0d || x <= -4503599627370496.0d)
            return x;
        double t = (double)(i64)x;
        if (t == 0.0d)
            return x * 0.0d;
        return t;
        }
    // largest integer not above x
    static double floor(double x)
        {
        double t = trunc(x);
        if (t > x)
            return t - 1.0d;
        return t;
        }
    // smallest integer not below x
    static double ceil(double x)
        {
        double t = trunc(x);
        if (t < x)
            return t + 1.0d;
        return t;
        }
    // nearest integer, halfway cases away from zero
    static double round(double x)
        {
        double t = trunc(x);
        double d = x - t;
        if (d >= 0.5d)
            return t + 1.0d;
        if (d <= -0.5d)
            return t - 1.0d;
        return t;
        }
    // x - n*y for n = trunc(x/y), exactly: the largest y * 2^k that fits is
    // taken off at each step, which loses nothing. NaN when y is 0 or x
    // infinite; x itself when y is infinite or x is +-0.
    static double fmod(double x, double y)
        {
        if (x != x || y != y || x - x != 0.0d || y == 0.0d)
            return _nan();
        if (y - y != 0.0d || x == 0.0d)
            return x;
        double r = _mag(x);
        double a = _mag(y);
        if (r < a)
            return x;
        double s = a;
        while (s <= r * 0.5d)
            s = s + s;
        while (s >= a)
            {
            if (r >= s)
                r = r - s;
            s = s * 0.5d;
            }
        if (r == 0.0d)
            return x * 0.0d;
        if (x < 0.0d)
            return r * -1.0d;
        return r;
        }
    // the angle of (x, y), in [-pi, pi]; atan2(+-0, -0) is +-pi
    static double atan2(double y, double x)
        {
        if (x != x || y != y)
            return _nan();
        double pi = 3.141592653589793d;
        if (y == 0.0d)
            {
            if (_neg(x))
                return _withSign(pi, y);
            return y;
            }
        if (x == 0.0d)
            return _withSign(pi * 0.5d, y);
        bool xinf = x - x != 0.0d;
        bool yinf = y - y != 0.0d;
        if (xinf)
            {
            if (yinf)
                {
                if (x > 0.0d)
                    return _withSign(pi * 0.25d, y);
                return _withSign(pi * 0.75d, y);
                }
            if (x > 0.0d)
                return _withSign(0.0d, y);
            return _withSign(pi, y);
            }
        if (yinf)
            return _withSign(pi * 0.5d, y);
        double a = atan(_mag(y / x));
        if (x < 0.0d)
            a = pi - a;
        return _withSign(a, y);
        }
    // arcsine, in [-pi/2, pi/2]; NaN for |x| > 1
    static double asin(double x)
        {
        if (x != x || x > 1.0d || x < -1.0d)
            return _nan();
        if (x == 0.0d)
            return x;
        return atan2(x, sqrt((1.0d - x) * (1.0d + x)));
        }
    // arccosine, in [0, pi]; NaN for |x| > 1
    static double acos(double x)
        {
        if (x != x || x > 1.0d || x < -1.0d)
            return _nan();
        return atan2(sqrt((1.0d - x) * (1.0d + x)), x);
        }
    // hyperbolic sine
    static double sinh(double x)
        {
        if (x != x || x == 0.0d || x - x != 0.0d)
            return x;
        double a = _mag(x);
        double r;
        if (a < 1.0d)
            {
            double z = a * a;
            double p = 1.0d / 51090942171709440000.0d;
            p = 1.0d / 121645100408832000.0d + z * p;
            p = 1.0d / 355687428096000.0d + z * p;
            p = 1.0d / 1307674368000.0d + z * p;
            p = 1.0d / 6227020800.0d + z * p;
            p = 1.0d / 39916800.0d + z * p;
            p = 1.0d / 362880.0d + z * p;
            p = 1.0d / 5040.0d + z * p;
            p = 1.0d / 120.0d + z * p;
            p = 1.0d / 6.0d + z * p;
            r = a + a * z * p;
            }
        else if (a < 709.0d)
            {
            double e = exp(a);
            r = 0.5d * (e - 1.0d / e);
            }
        else
            {
            double h = exp(0.5d * a);
            r = (0.5d * h) * h;
            }
        return _withSign(r, x);
        }
    // hyperbolic cosine
    static double cosh(double x)
        {
        if (x != x)
            return x;
        double a = _mag(x);
        if (a - a != 0.0d)
            return a;
        if (a < 709.0d)
            {
            double e = exp(a);
            return 0.5d * (e + 1.0d / e);
            }
        double h = exp(0.5d * a);
        return (0.5d * h) * h;
        }
    // hyperbolic tangent
    static double tanh(double x)
        {
        if (x != x || x == 0.0d)
            return x;
        double a = _mag(x);
        double r = 1.0d;
        if (a <= 22.0d)
            {
            double e = _expm1(2.0d * a);
            r = e / (e + 2.0d);
            }
        return _withSign(r, x);
        }
    // base-10 and base-2 logarithms; -inf at 0, NaN below, +inf at +inf
    static double log10(double x)
        {
        if (x != x || x - x != 0.0d && x > 0.0d)
            return x;
        if (x < 0.0d)
            return _nan();
        if (x == 0.0d)
            return _inf() * -1.0d;
        return ln(x) / 2.302585092994046d;
        }
    static double log2(double x)
        {
        if (x != x || x - x != 0.0d && x > 0.0d)
            return x;
        if (x < 0.0d)
            return _nan();
        if (x == 0.0d)
            return _inf() * -1.0d;
        return ln(x) / 0.6931471805599453d;
        }
    // sqrt(x^2 + y^2) without overflow; +inf if either is infinite, even
    // beside a NaN
    static double hypot(double x, double y)
        {
        if (x - x != 0.0d && x == x || y - y != 0.0d && y == y)
            return _inf();
        if (x != x || y != y)
            return _nan();
        double a = _mag(x);
        double b = _mag(y);
        if (a < b)
            {
            double t = a;
            a = b;
            b = t;
            }
        if (b == 0.0d)
            return a;
        double r = b / a;
        return a * sqrt(1.0d + r * r);
        }
    // cube root, negative for a negative x
    static double cbrt(double x)
        {
        if (x != x || x == 0.0d || x - x != 0.0d)
            return x;
        double a = _mag(x);
        double y = exp(ln(a) / 3.0d);
        y = y - (y * y * y - a) / (3.0d * y * y);
        y = y - (y * y * y - a) / (3.0d * y * y);
        return _withSign(y, x);
        }
    static float asin(float x)
        {
        return (float)asin((double)x);
        }
    static float acos(float x)
        {
        return (float)acos((double)x);
        }
    static float sinh(float x)
        {
        return (float)sinh((double)x);
        }
    static float cosh(float x)
        {
        return (float)cosh((double)x);
        }
    static float tanh(float x)
        {
        return (float)tanh((double)x);
        }
    static float log10(float x)
        {
        return (float)log10((double)x);
        }
    static float log2(float x)
        {
        return (float)log2((double)x);
        }
    static float cbrt(float x)
        {
        return (float)cbrt((double)x);
        }
    static float floor(float x)
        {
        return (float)floor((double)x);
        }
    static float ceil(float x)
        {
        return (float)ceil((double)x);
        }
    static float round(float x)
        {
        return (float)round((double)x);
        }
    static float trunc(float x)
        {
        return (float)trunc((double)x);
        }
    static float atan2(float y, float x)
        {
        return (float)atan2((double)y, (double)x);
        }
    static float hypot(float x, float y)
        {
        return (float)hypot((double)x, (double)y);
        }
    static float fmod(float x, float y)
        {
        return (float)fmod((double)x, (double)y);
        }
    // true for a NaN, the one value not equal to itself
    static bool isNaN(double x)
        {
        return x != x;
        }
    static bool isNaN(float x)
        {
        return x != x;
        }
    // true unless x is a NaN or an infinity (for which x - x is NaN)
    static bool isFinite(double x)
        {
        return x - x == 0.0d;
        }
    static bool isFinite(float x)
        {
        return x - x == (float)0.0d;
        }

    // ── Math constants (zero-arg methods; float + double overloads) ──
    // xtc resolves the nullary float/double overloads by return-type
    // context — same as the Atari version.
    static float E(void)
        {
        return 2.71828182845904523536;
        }
    static float LOG2E(void)
        {
        return 1.44269504088896340736;
        }
    static float LOG10E(void)
        {
        return 0.43429448190325182765;
        }
    static float LN2(void)
        {
        return 0.69314718055994530942;
        }
    static float LN10(void)
        {
        return 2.30258509299404568402;
        }
    static float PI(void)
        {
        return 3.14159265358979323846;
        }
    static float PI_2(void)
        {
        return 1.57079632679489661923;
        }
    static float PI_4(void)
        {
        return 0.78539816339744830962;
        }
    static float INV_PI(void)
        {
        return 0.31830988618379067154;
        }
    static float TWO_PI(void)
        {
        return 6.28318530717958647692;
        }
    static float TWO_SQRTPI(void)
        {
        return 1.12837916709551257390;
        }
    static float SQRT2(void)
        {
        return 1.41421356237309504880;
        }
    static float SQRT1_2(void)
        {
        return 0.70710678118654752440;
        }

    static double E(void)
        {
        return 2.71828182845904523536d;
        }
    static double LOG2E(void)
        {
        return 1.44269504088896340736d;
        }
    static double LOG10E(void)
        {
        return 0.43429448190325182765d;
        }
    static double LN2(void)
        {
        return 0.69314718055994530942d;
        }
    static double LN10(void)
        {
        return 2.30258509299404568402d;
        }
    static double PI(void)
        {
        return 3.14159265358979323846d;
        }
    static double PI_2(void)
        {
        return 1.57079632679489661923d;
        }
    static double PI_4(void)
        {
        return 0.78539816339744830962d;
        }
    static double INV_PI(void)
        {
        return 0.31830988618379067154d;
        }
    static double TWO_PI(void)
        {
        return 6.28318530717958647692d;
        }
    static double TWO_SQRTPI(void)
        {
        return 1.12837916709551257390d;
        }
    static double SQRT2(void)
        {
        return 1.41421356237309504880d;
        }
    static double SQRT1_2(void)
        {
        return 0.70710678118654752440d;
        }
    }
