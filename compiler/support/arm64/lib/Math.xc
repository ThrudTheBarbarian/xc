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

// Math.xc — arm64 (native-codegen) math + PRNG.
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
//   • PRNG (setSeed / step / rand*): the same Marsaglia xorshift
//     (7, 9, 8) reimplemented in pure xtc on the 16-bit state, so the
//     sequence matches the Atari version bit-for-bit.
//   • Transcendentals (sqrt / sin / cos / tan / atan): thin wrappers over the
//     host C library (libm), provided by the corpus C stub as `_xm_*` externs
//     (mirrors `_putc`).  ln, exp, pow, tanh, sin, cos, atan and atan2 are
//     the deterministic routines of MathDet.xc instead: the same bits on
//     every target (#2107, #2145).
//   • Constants: float / double literals (the Atari version's byte-list
//     {$..} encodings are 5-byte-Atari-format-specific and would not
//     decode on arm64's IEEE floats).
//
// abs() and the integer helpers are plain xtc arithmetic.

#import "MathDet.xc"   // exp, ln, pow, tanh, sin, cos, atan, atan2: deterministic

// ── libm wrappers, provided by the corpus C stub (no body here) ──────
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

// ── the rest of Math (#1469) ─────────────────────────────────────────
float _xm_asinf(float x);
double _xm_asin(double x);
float _xm_acosf(float x);
double _xm_acos(double x);
float _xm_sinhf(float x);
double _xm_sinh(double x);
float _xm_coshf(float x);
double _xm_cosh(double x);
float _xm_tanhf(float x);
double _xm_tanh(double x);
float _xm_log10f(float x);
double _xm_log10(double x);
float _xm_log2f(float x);
double _xm_log2(double x);
float _xm_cbrtf(float x);
double _xm_cbrt(double x);
float _xm_atan2f(float y, float x);
double _xm_atan2(double y, double x);
float _xm_hypotf(float x, float y);
double _xm_hypot(double x, double y);
float _xm_fmodf(float x, float y);
double _xm_fmod(double x, double y);

// ── host PRNG, provided by libxt.a (best-of-breed: use libc random) ──
void _xt_srand(u32 seed);
u32 _xt_rand_u32(void);
float _xt_rand_f(void);
double _xt_rand_d(void);
// libc random() directly, so the float/double rand() conversions live in xtc
// IR (inlinable + foldable) instead of behind the opaque _xt_rand_f/_d C
// wrapper. random() defaults to seed 1 == _xt_srand(1), matching the wrapper's
// lazy seed; setSeed still routes through _xt_srand. The value is in [0,2^31-1]
// so it fits i32, and 2147483648.0 == (float)RAND_MAX + 1.0f == 2^31.
i32 random(void);

class Math
    {
    u8 seedLo;
    u8 seedHi;

    void init(void)
        {
        // Best-of-breed host build: the PRNG is the host's optimised libc
        // random() (via libxt.a), not a reimplemented xorshift. It seeds
        // deterministically on first use; nothing to do here. seedLo/seedHi
        // remain as the scratch the integer rand() overloads read after a
        // host draw (see step()).
        }

    // ── Seed the PRNG (delegates to the host) ────────────────────────
    static void setSeed(u16 seed)
        {
        _xt_srand((u32)seed);
        }

    // ── Advance the state from the host PRNG ─────────────────────────
    // Pulls a 16-bit value from libc random() into seedLo/seedHi, so the
    // integer rand() overloads below are unchanged.
    static void step(void)
        {
        u16 s = (u16)_xt_rand_u32();
        seedLo = (u8)(s & $FF);
        seedHi = (u8)(s >> 8);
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
        // Inlined _xt_rand_f: 0.5 + (random()/2^31)*0.5, all f32 (matches the
        // C wrapper bit-for-bit) — but now visible to the IR inliner, so a hot
        // caller collapses to `bl random` + inline fp math like clang does.
        return 0.5 + ((float)random() / 2147483648.0) * 0.5;
        }

    // ── rand (double): [0.5, 1.0) ────────────────────────────────────
    static double rand(void)
        {
        // Inlined _xt_rand_d: 0.5 + (random()/2^31)*0.5 in f64 (2147483648.0d
        // == (double)RAND_MAX + 1.0). Same relocation as the float overload.
        return 0.5d + ((double)random() / 2147483648.0d) * 0.5d;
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
        return xcFdetLn(val);
        }
    static float exp(float x)
        {
        return xcFdetExp(x);
        }

    // ── pow (float) ──────────────────────────────────────────────────
    static float pow(float val, float power)
        {
        return xcFdetPow(val, power);
        }
    static float pow(float val, i16 power)
        {
        return xcFdetPow(val, (float)power);
        }

    // ── trig (float) ─────────────────────────────────────────────────
    static float sin(float angle)
        {
        return xcFdetSin(angle);
        }
    static float cos(float angle)
        {
        return xcFdetCos(angle);
        }
    static float tan(float angle)
        {
        return _xm_tanf(angle);
        }
    static float atan(float x)
        {
        return xcFdetAtan(x);
        }

    // ── trig / transcendental (double) ───────────────────────────────
    static double sin(double angle)
        {
        return xcFdetSin64(angle);
        }
    static double cos(double angle)
        {
        return xcFdetCos64(angle);
        }
    static double tan(double angle)
        {
        return _xm_tan(angle);
        }
    static double atan(double x)
        {
        return xcFdetAtan64(x);
        }
    static double ln(double val)
        {
        return xcFdetLn64(val);
        }
    static double exp(double x)
        {
        return xcFdetExp64(x);
        }

    // ── pow (double) ─────────────────────────────────────────────────
    static double pow(double val, double power)
        {
        return xcFdetPow64(val, power);
        }
    static double pow(double val, i16 power)
        {
        return xcFdetPow64(val, (double)power);
        }
    static double pow(double val, i32 power)
        {
        return xcFdetPow64(val, (double)power);
        }
    static double pow(double val, u32 power)
        {
        return xcFdetPow64(val, (double)power);
        }

    // ── the rest of Math (#1469) ─────────────────────────────────────
    // Each target's own maths library, with IEEE 754 / C Annex F values at
    // the edges (the Math page lists them): NaN in gives NaN out, and a
    // value outside a function's domain gives NaN, so a caller can show a
    // gap rather than a made-up value.
    // arcsine, in [-pi/2, pi/2]; NaN for |x| > 1
    static double asin(double x)
        {
        return _xm_asin(x);
        }
    static float asin(float x)
        {
        return _xm_asinf(x);
        }
    // arccosine, in [0, pi]; NaN for |x| > 1
    static double acos(double x)
        {
        return _xm_acos(x);
        }
    static float acos(float x)
        {
        return _xm_acosf(x);
        }
    // hyperbolic sine
    static double sinh(double x)
        {
        return _xm_sinh(x);
        }
    static float sinh(float x)
        {
        return _xm_sinhf(x);
        }
    // hyperbolic cosine
    static double cosh(double x)
        {
        return _xm_cosh(x);
        }
    static float cosh(float x)
        {
        return _xm_coshf(x);
        }
    // hyperbolic tangent
    static double tanh(double x)
        {
        return xcFdetTanh64(x);
        }
    static float tanh(float x)
        {
        return xcFdetTanh(x);
        }
    // base-10 logarithm; -inf at 0, NaN below
    static double log10(double x)
        {
        return _xm_log10(x);
        }
    static float log10(float x)
        {
        return _xm_log10f(x);
        }
    // base-2 logarithm; -inf at 0, NaN below
    static double log2(double x)
        {
        return _xm_log2(x);
        }
    static float log2(float x)
        {
        return _xm_log2f(x);
        }
    // cube root, negative for a negative x
    static double cbrt(double x)
        {
        return _xm_cbrt(x);
        }
    static float cbrt(float x)
        {
        return _xm_cbrtf(x);
        }
    // the angle of (x, y), in [-pi, pi]; atan2(+-0, -0) is +-pi
    static double atan2(double y, double x)
        {
        return xcFdetAtan264(y, x);
        }
    static float atan2(float y, float x)
        {
        return xcFdetAtan2(y, x);
        }
    // sqrt(x^2 + y^2) without overflow; +inf if either is infinite, even beside a NaN
    static double hypot(double x, double y)
        {
        return _xm_hypot(x, y);
        }
    static float hypot(float x, float y)
        {
        return _xm_hypotf(x, y);
        }
    // The exact roundings, in xc (no library needed; the instructions
    // clang would use for them are not in the runtime's assembler).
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
    static float trunc(float x)
        {
        return (float)trunc((double)x);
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
    // x - n*y for n = trunc(x/y), exactly; NaN when y is 0 or x infinite
    static double fmod(double x, double y)
        {
        return _xm_fmod(x, y);
        }
    static float fmod(float x, float y)
        {
        return _xm_fmodf(x, y);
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
