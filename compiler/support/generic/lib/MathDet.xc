// MathDet.xc — deterministic exp, ln, pow, tanh, sin, cos, atan and atan2
// for float and double.
//
// The routines the Math class calls for exp, ln, pow, tanh, sin, cos, atan
// and atan2 on the CPU, and which a GPU kernel prints as helper functions
// (the par emitters recognise the names xcFdet*): the same IEEE operations in
// the same order on every machine, so a result computed on one CPU target or
// GPU matches the bits of one computed on another.
//
// No FMA, no library calls, and no floating-point tables beyond a few
// hundred bytes of read-only integers: only IEEE add, subtract, multiply,
// divide (correctly rounded on every CPU and, under :goal(accuracy), on every
// GPU), compare, conversions between float and integer, and integer bit
// operations. The only tables are the 2/pi words and PIo2 chunks of the
// sin/cos range reductions, under 1 KB in all (see the sin/cos section). The
// float routines use only float and 32-bit integer arithmetic, so a GPU
// without double or 64-bit integers runs them as they are. No float operation in them has a subnormal operand or result: a
// subnormal input is normalised in integer bits, a subnormal result is
// rounded from the bits (xcSfDetScaleDown32), and every intermediate stays in
// float's normal range or is too small to change the sum it joins. A GPU that
// flushes subnormal floats to zero therefore returns the same bits. The double
// routines run on the CPUs and on CUDA, which keep subnormal doubles.
//
// The algorithms are FreeBSD msun's (from Sun's fdlibm): e_expf.c / e_exp.c,
// e_logf.c / e_log.c, e_powf.c / e_pow.c, s_expm1f.c / s_expm1.c,
// s_sinf.c / s_cosf.c / k_sinf.c / k_cosf.c, s_sin.c / s_cos.c / k_sin.c /
// k_cos.c / e_rem_pio2.c / k_rem_pio2.c, s_atanf.c / e_atan2f.c and
// s_atan.c / e_atan2.c, ported operation for operation. The changes:
//   - a NaN result is the canonical quiet NaN (0x7FC00000 /
//     0x7FF8000000000000), whatever the input's payload;
//   - float: subnormal inputs and results in integer bits, as above;
//   - pow: fdlibm's shortcut for |y| > 2^27 (float) / 2^31 (double) with x
//     close to 1 is gone: it returned 0 or infinity for results in range
//     (float) and lost up to several hundred ulps (double). Only the inputs
//     whose result certainly overflows or underflows return early; the rest
//     take the general path. pow(x, 0.5) is no longer sqrt(x), and pow(x, 2)
//     is x * x only where x * x stays a normal float; |y| < 2^-40 (float)
//     gives 1 at once;
//   - tanh: fdlibm's -t/(t+2) for |x| < 1 reaches 2.2 ulp. Below 0.55 tanh is
//     an odd minimax polynomial, x + x^3 P(x^2); from 0.55 to 1 a minimax
//     polynomial in x - 0.78125; from 1 it is fdlibm's 1 - 2/(expm1(2|x|)+2).
//     (Coefficients by the Remez algorithm against tanh in high precision.);
//   - sin, cos, atan, atan2: see the section below for the changes (a
//     compensated float cosine kernel and medium-angle reduction, an exact
//     integer Payne-Hanek for large float arguments, and the quotient's
//     rounding error carried into a single-rounded final sum in atan/atan2).
//
// Accuracy, measured against a high-precision reference (tests/ulp):
// exhaustively over all 2^32 float inputs for exp, ln, tanh, sin, cos and
// atan; by large samples and boundary sweeps for pow, atan2 and the double
// functions. exp, ln, tanh, sin, cos, atan and atan2 are within 1 ulp, pow
// within 2 ulp (see the Math page for the measured figures). Edge values
// follow IEEE 754 / C Annex F.
//
// This file is part of the xcc runtime library (GPL v3 with the runtime
// exception; see Math.xc). The fdlibm code it ports carries Sun's notice:
//
// ====================================================
// Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
//
// Developed at SunPro, a Sun Microsystems, Inc. business.
// Permission to use, copy, modify, and distribute this
// software is freely granted, provided that this notice
// is preserved.
// ====================================================
//
// The float versions were converted from the double ones by Ian Lance Taylor,
// Cygnus Support.
#import "ParSoftFloat.xc"

// A double's bits and back, in the same style as ParSoftFloat.xc's xcF32Bits /
// xcF32FromBits (the GPU emitters turn all four into bit casts).
u64 xcSf64Bits(double d)
    {
    return *(u64*)&d;
    }

double xcSf64FromBits(u64 u)
    {
    return *(double*)&u;
    }

// 1/x of a finite nonzero float, rounded to the nearest float. Subnormal
// inputs and subnormal results are handled in integer bits (no arithmetic on
// subnormal values), so a GPU that flushes subnormals returns the same bits.
float xcSfDetRcp32(float x)
    {
    u32 b = xcF32Bits(x);
    u32 sign = b & (u32)0x80000000;
    u32 ab = b & (u32)0x7FFFFFFF;
    if (ab == (u32)0)
        return xcF32FromBits(sign | (u32)0x7F800000);
    if (ab == (u32)0x7F800000)
        return xcF32FromBits(sign);
    u32 ex = ab >> (u32)23;
    u32 mant;
    i32 k;
    if (ex != (u32)0)
        {
        mant = (ab & (u32)0x7FFFFF) | (u32)0x800000;
        k = (i32)ex - (i32)127;
        }
    else
        {
        u32 t = ab;
        i32 sh = (i32)0;
        while ((t & (u32)0x800000) == (u32)0)
            {
            t = t << (u32)1;
            sh = sh + (i32)1;
            }
        mant = t;
        k = (i32)0 - (i32)126 - sh;
        }
    // x = mant * 2^(k - 23), so 1/x = (1/mant) * 2^(23 - k)
    if (k >= (i32)126)
        {
        // subnormal result: in units of 2^-149 it is 2^(172 - k) / mant.
        // Long division in bits: an integer / or % carries a divide-by-zero
        // error message a GPU helper cannot reach. In 32-bit integers (a
        // Vulkan device may have no 64-bit ones): the quotient's bits above
        // 2^(172 - k - 23) are 0, so the division starts with 2^23 there.
        i32 bi = (i32)172 - k - (i32)23;
        u32 q = (u32)0;
        u32 rem = (u32)0x800000;
        while (bi >= (i32)0)
            {
            if (rem >= mant)
                {
                rem = rem - mant;
                q = q | ((u32)1 << (u32)bi);
                }
            rem = rem << (u32)1;
            bi = bi - (i32)1;
            }
        if (rem > mant || (rem == mant && (q & (u32)1) != (u32)0))
            q = q + (u32)1;
        return xcF32FromBits(sign | q);
        }
    float q = 1.0 / (float)mant;
    u32 qb = xcF32Bits(q);
    i32 expo = (i32)(qb >> (u32)23) + (i32)23 - k;
    if (expo >= (i32)255)
        return xcF32FromBits(sign | (u32)0x7F800000);
    return xcF32FromBits(sign | ((u32)expo << (u32)23) | (qb & (u32)0x7FFFFF));
    }

// y * 2^k for a normal float y, rounded to nearest even from the bits: what
// fdlibm's multiplication by 2^k gives (one rounding), without arithmetic on
// a subnormal result. For a result below float's normal range.
float xcSfDetScaleDown32(float y, i32 k)
    {
    u32 b = xcF32Bits(y);
    u32 sign = b & (u32)0x80000000;
    i32 e = (i32)((b >> (u32)23) & (u32)0xFF) + k;
    u32 m = (b & (u32)0x7FFFFF) | (u32)0x800000;
    if (e >= (i32)1)
        return xcF32FromBits(sign | ((u32)e << (u32)23) | (m & (u32)0x7FFFFF));
    // In units of 2^-149 the result is m * 2^(e - 1): shift right by 1 - e.
    u32 s = (u32)((i32)1 - e);
    if (s > (u32)24)
        return xcF32FromBits(sign);
    u32 q = m >> s;
    u32 rem = m & (((u32)1 << s) - (u32)1);
    u32 half = (u32)1 << (s - (u32)1);
    if (rem > half || (rem == half && (q & (u32)1) != (u32)0))
        q = q + (u32)1;
    return xcF32FromBits(sign | q);
    }

// The bits of a subnormal float |x| (0 < ix < 0x800000) as those of x * 2^sc
// for sc = 25 (ln) or 24 (pow): normalised in integer arithmetic.
u32 xcSfDetNormBits32(u32 ix, i32 sc)
    {
    u32 sh = xcSfClz(ix) - (u32)8;
    return ((u32)(sc + (i32)1 - (i32)sh) << (u32)23) | ((ix << sh) & (u32)0x7FFFFF);
    }

// ── float ────────────────────────────────────────────────────────────────

// exp(x): e_expf.c. x = k ln2 + r, |r| <= ln2/2, exp(r) = 1 + r + r c/(2 - c)
// with c = r - r^2 (P1 + r^2 P2).
float xcFdetExp(float x)
    {
    u32 hx = xcF32Bits(x);
    u32 xsb = hx >> (u32)31;
    hx = hx & (u32)0x7FFFFFFF;
    if (hx >= (u32)0x42B17218)              // |x| >= 88.721...
        {
        if (hx > (u32)0x7F800000)
            return xcF32FromBits((u32)0x7FC00000);
        if (hx == (u32)0x7F800000)
            return xsb == (u32)0 ? x : 0.0f;
        if (x > 88.7216797f)
            return xcF32FromBits((u32)0x7F800000);
        if (x < -103.972084f)
            return 0.0f;
        }
    float hi = 0.0f;
    float lo = 0.0f;
    i32 k = 0;
    if (hx > (u32)0x3EB17218)               // |x| > 0.5 ln2
        {
        if (hx < (u32)0x3F851592)           // and |x| < 1.5 ln2
            {
            if (xsb == (u32)0)
                {
                hi = x - 0.693145752f;
                lo = 1.42860677e-06f;
                k = 1;
                }
            else
                {
                hi = x + 0.693145752f;
                lo = -1.42860677e-06f;
                k = -1;
                }
            }
        else
            {
            k = (i32)(1.44269502f * x + (xsb == (u32)0 ? 0.5f : -0.5f));
            float tk = (float)k;
            hi = x - tk * 0.693145752f;     // exact
            lo = tk * 1.42860677e-06f;
            }
        x = hi - lo;
        }
    else if (hx < (u32)0x39000000)          // |x| < 2^-14
        return 1.0f + x;
    float t = x * x;
    float c = x - t * (0.166666254f + t * -0.00276673329f);
    if (k == 0)
        return 1.0f - ((x * c) / (c - 2.0f) - x);
    float y = 1.0f - ((lo - (x * c) / (2.0f - c)) - hi);
    if (k >= -125)
        {
        if (k == 128)
            return y * 2.0f * 1.70141183e+38f;
        return y * xcF32FromBits((u32)(127 + k) << (u32)23);
        }
    return xcSfDetScaleDown32(y, k);
    }

// ln(x): e_logf.c. x = 2^k (1 + f), sqrt(2)/2 <= 1 + f < sqrt(2); with
// s = f/(2 + f), ln(1 + f) = f - (f^2/2 - s (f^2/2 + R(s^2))).
float xcFdetLn(float x)
    {
    i32 ix = (i32)xcF32Bits(x);
    i32 k = 0;
    if (ix < 0x00800000)                    // x < 2^-126: negative, zero or subnormal
        {
        if ((ix & 0x7FFFFFFF) == 0)
            return xcF32FromBits((u32)0xFF800000);
        if (ix < 0)
            return xcF32FromBits((u32)0x7FC00000);
        k = -25;                            // subnormal: as x * 2^25
        ix = (i32)xcSfDetNormBits32((u32)ix, 25);
        }
    if (ix >= 0x7F800000)
        return ix == 0x7F800000 ? x : xcF32FromBits((u32)0x7FC00000);
    k = k + ((ix >> 23) - 127);
    ix = ix & 0x007FFFFF;
    i32 i = (ix + (0x95F64 << 3)) & 0x800000;
    float xn = xcF32FromBits((u32)(ix | (i ^ 0x3F800000)));   // x or x/2
    k = k + (i >> 23);
    float f = xn - 1.0f;
    if ((0x007FFFFF & (0x8000 + ix)) < 0xC000)      // -2^-9 <= f < 2^-9
        {
        if (f == 0.0f)
            {
            if (k == 0)
                return 0.0f;
            float dk0 = (float)k;
            return dk0 * 0.693138123f + dk0 * 9.05800061e-06f;
            }
        float R0 = (f * f) * (0.5f - 0.333333343f * f);
        if (k == 0)
            return f - R0;
        float dk1 = (float)k;
        return dk1 * 0.693138123f - ((R0 - dk1 * 9.05800061e-06f) - f);
        }
    float s = f / (2.0f + f);
    float dk = (float)k;
    float z = s * s;
    i32 i2 = ix - (0x6147A << 3);
    float w = z * z;
    i32 j = (0x6B851 << 3) - ix;
    float t1 = w * (0.400009722f + w * 0.242790788f);
    float t2 = z * (0.666666627f + w * 0.284987867f);
    i2 = i2 | j;
    float R = t2 + t1;
    if (i2 > 0)
        {
        float hfsq = (0.5f * f) * f;
        if (k == 0)
            return f - (hfsq - s * (hfsq + R));
        return dk * 0.693138123f - ((hfsq - (s * (hfsq + R) + dk * 9.05800061e-06f)) - f);
        }
    if (k == 0)
        return f - s * (f - R);
    return dk * 0.693138123f - ((s * (f - R) - dk * 9.05800061e-06f) - f);
    }

// exp(x) - 1 for 2 <= x < 18 (tanh's only use): s_expm1f.c's path for
// that range, where 3 <= k <= 26.
float xcSfDetExpm1Big32(float x)
    {
    i32 k = (i32)(1.44269502f * x + 0.5f);
    float tk = (float)k;
    float hi = x - tk * 0.693138123f;       // exact
    float lo = tk * 9.05800061e-06f;
    float r = hi - lo;
    float c = (hi - r) - lo;
    float hfx = 0.5f * r;
    float hxs = r * hfx;
    float r1 = 1.0f + hxs * (-0.0333332121f + hxs * 0.00158071704f);
    float t = 3.0f - r1 * hfx;
    float e = hxs * ((r1 - t) / (6.0f - r * t));
    float twopk = xcF32FromBits((u32)(127 + k) << (u32)23);
    e = r * (e - c) - c;
    e = e - hxs;
    float y = 0.0f;
    if (k < 23)
        {
        float tm = xcF32FromBits((u32)(0x3F800000 - (0x1000000 >> k)));   // 1 - 2^-k
        y = tm - (e - r);
        }
    else
        {
        float tm = xcF32FromBits((u32)(127 - k) << (u32)23);              // 2^-k
        y = r - (e + tm);
        y = y + 1.0f;
        }
    return y * twopk;
    }

// tanh(x): x below 2^-12; x + x^3 P(x^2) below 0.55; a polynomial in
// x - 0.78125 to 1; 1 - 2/(expm1(2|x|) + 2) to 9; then 1. Odd.
float xcFdetTanh(float x)
    {
    u32 jx = xcF32Bits(x);
    u32 ix = jx & (u32)0x7FFFFFFF;
    if (ix >= (u32)0x7F800000)
        {
        if (ix > (u32)0x7F800000)
            return xcF32FromBits((u32)0x7FC00000);
        return (jx >> (u32)31) == (u32)0 ? 1.0f : -1.0f;
        }
    if (ix < (u32)0x39800000)               // |x| < 2^-12
        return x;
    float ax = xcF32FromBits(ix);
    float z = 0.0f;
    if (ix < (u32)0x3F0CCCCD)               // |x| < 0.55
        {
        float zz = ax * ax;
        float p = -0.333333313f + zz * (0.133331135f + zz * (-0.053909447f + zz * (0.0213094801f + zz * -0.00661037862f)));
        z = ax + ax * (zz * p);
        }
    else if (ix < (u32)0x3F800000)          // |x| < 1
        {
        float d = ax - 0.78125f;            // exact
        float q = -0.374436617f + d * (0.0536542162f + d * (0.0897860825f + d * (-0.063851811f + d * (0.0024063061f + d * 0.0196295008f))));
        float r = -1.87106224e-08f + d * (0.573037624f + d * q);
        z = 0.653423607f + r;
        }
    else if (ix < (u32)0x41100000)          // |x| < 9
        {
        float t = xcSfDetExpm1Big32(2.0f * ax);
        z = 1.0f - 2.0f / (t + 2.0f);
        }
    else
        z = 1.0f;
    return (jx >> (u32)31) == (u32)0 ? z : -z;
    }

// pow(x, y): e_powf.c. log2|x| in extended precision (t1 + t2), times y in
// extended precision, then 2^(y log2|x|); special cases from the bits.
float xcFdetPow(float x, float y)
    {
    i32 hx = (i32)xcF32Bits(x);
    i32 hy = (i32)xcF32Bits(y);
    i32 ix = hx & 0x7FFFFFFF;
    i32 iy = hy & 0x7FFFFFFF;
    if (iy == 0)                            // x^0 = 1
        return 1.0f;
    if (hx == 0x3F800000)                   // 1^y = 1, even for a NaN y
        return 1.0f;
    if (ix > 0x7F800000 || iy > 0x7F800000)
        return xcF32FromBits((u32)0x7FC00000);
    // yisint: 0 y is not an integer, 1 an odd integer, 2 an even integer
    // (worked out only for x < 0).
    i32 yisint = 0;
    if (hx < 0)
        {
        if (iy >= 0x4B800000)
            yisint = 2;
        else if (iy >= 0x3F800000)
            {
            i32 ke = (iy >> 23) - 0x7F;
            i32 jy = iy >> (23 - ke);
            if ((jy << (23 - ke)) == iy)
                yisint = 2 - (jy & 1);
            }
        }
    if (iy == 0x7F800000)                   // y is +-inf
        {
        if (ix == 0x3F800000)
            return 1.0f;                    // (-1)^+-inf = 1
        if (ix > 0x3F800000)
            return hy >= 0 ? y : 0.0f;      // (|x| > 1)^+-inf = inf, 0
        return hy < 0 ? -y : 0.0f;          // (|x| < 1)^-+inf = inf, 0
        }
    if (iy == 0x3F800000)                   // y is +-1
        return hy < 0 ? xcSfDetRcp32(x) : x;
    if (hy == 0x40000000 && ix >= 0x20000000)
        return x * x;                       // y is 2, and x * x is normal
    if (ix == 0x7F800000 || ix == 0 || ix == 0x3F800000)
        {
        // x is +-0, +-inf, +-1: |x|^y is |x|, or 1/|x| for y < 0.
        u32 zb = (u32)ix;
        if (hy < 0)
            zb = ix == 0 ? (u32)0x7F800000 : (ix == 0x7F800000 ? (u32)0 : (u32)0x3F800000);
        if (hx < 0)
            {
            if (((ix - 0x3F800000) | yisint) == 0)
                return xcF32FromBits((u32)0x7FC00000);     // (-1)^non-integer
            if (yisint == 1)
                zb = zb | (u32)0x80000000;                  // (x < 0)^odd
            }
        return xcF32FromBits(zb);
        }
    i32 n = (i32)(((u32)hx >> (u32)31) - (u32)1);
    if ((n | yisint) == 0)                  // (x < 0)^non-integer is NaN
        return xcF32FromBits((u32)0x7FC00000);
    // The sign of the result: negative for (x < 0)^odd.
    u32 sn = ((n | (yisint - 1)) == 0) ? (u32)0x80000000 : (u32)0;
    if (iy > 0x4D000000)                    // |y| > 2^27
        {
        // |y ln x| > 128 for x below 1 - 16 2^-24 or above 1 + 8 2^-23:
        // certain overflow or underflow.
        if (ix < 0x3F7FFFF0)
            return xcF32FromBits(sn | (hy < 0 ? (u32)0x7F800000 : (u32)0));
        if (ix > 0x3F800008)
            return xcF32FromBits(sn | (hy > 0 ? (u32)0x7F800000 : (u32)0));
        }
    if (iy < 0x2B800000)                    // |y| < 2^-40: |y log2 x| < 2^-32
        return 1.0f;
    n = 0;
    if (ix < 0x00800000)                    // subnormal x: as x * 2^24
        {
        ix = (i32)xcSfDetNormBits32((u32)ix, 24);
        n = n - 24;
        }
    n = n + ((ix >> 23) - 0x7F);
    i32 j = ix & 0x007FFFFF;
    ix = j | 0x3F800000;                    // |x| normalised to [1, 2)
    i32 k = 0;
    if (j <= 0x1CC471)                      // |x| < sqrt(3/2)
        k = 0;
    else if (j < 0x5DB3D7)                  // |x| < sqrt(3)
        k = 1;
    else
        {
        k = 0;
        n = n + 1;
        ix = ix - 0x00800000;
        }
    float ax = xcF32FromBits((u32)ix);
    float bp = k == 0 ? 1.0f : 1.5f;
    float dp_h = k == 0 ? 0.0f : 0.584960938f;
    float dp_l = k == 0 ? 0.0f : 1.56322085e-06f;
    // s = s_h + s_l = (x - 1)/(x + 1) or (x - 1.5)/(x + 1.5)
    float u = ax - bp;
    float v = 1.0f / (ax + bp);
    float s = u * v;
    float s_h = xcF32FromBits(xcF32Bits(s) & (u32)0xFFFFF000);
    i32 is = ((ix >> 1) & (i32)0xFFFFF000) | 0x20000000;
    float t_h = xcF32FromBits((u32)(is + 0x00400000 + (k << 21)));   // ax + bp, high part
    float t_l = ax - (t_h - bp);
    float s_l = v * ((u - s_h * t_h) - s_h * t_l);
    // log(ax)
    float s2 = s * s;
    float r = (s2 * s2) * (0.600000024f + s2 * (0.428571433f + s2 * (0.333333343f + s2 * (0.272728115f + s2 * (0.230660751f + s2 * 0.206975013f)))));
    r = r + s_l * (s_h + s);
    s2 = s_h * s_h;
    t_h = (3.0f + s2) + r;
    t_h = xcF32FromBits(xcF32Bits(t_h) & (u32)0xFFFFF000);
    t_l = r - ((t_h - 3.0f) - s2);
    // u + v = s (1 + ...)
    u = s_h * t_h;
    v = s_l * t_h + t_l * s;
    // 2/(3 log2) (s + ...)
    float p_h = u + v;
    p_h = xcF32FromBits(xcF32Bits(p_h) & (u32)0xFFFFF000);
    float p_l = v - (p_h - u);
    float z_h = 0.961914062f * p_h;         // cp_h + cp_l = 2/(3 ln2)
    float z_l = (-0.000117368574f * p_h + p_l * 0.961796701f) + dp_l;
    // log2(ax) = (s + ...) 2/(3 ln2) = n + dp_h + z_h + z_l
    float tn = (float)n;
    float t1 = ((z_h + z_l) + dp_h) + tn;
    t1 = xcF32FromBits(xcF32Bits(t1) & (u32)0xFFFFF000);
    float t2 = z_l - (((t1 - tn) - dp_h) - z_h);
    // (y1 + y2) (t1 + t2)
    float y1 = xcF32FromBits(xcF32Bits(y) & (u32)0xFFFFF000);
    p_l = (y - y1) * t1 + y * t2;
    p_h = y1 * t1;
    float z = p_l + p_h;
    i32 jz = (i32)xcF32Bits(z);
    if (jz > 0x43000000)                    // z > 128: overflow
        return xcF32FromBits(sn | (u32)0x7F800000);
    if (jz == 0x43000000)                   // z == 128
        {
        if (p_l + 4.29956657e-08f > z - p_h)
            return xcF32FromBits(sn | (u32)0x7F800000);
        }
    else if ((jz & 0x7FFFFFFF) > 0x43160000) // z < -150: underflow
        return xcF32FromBits(sn);
    else if ((u32)jz == (u32)0xC3160000)    // z == -150
        {
        if (p_l <= z - p_h)
            return xcF32FromBits(sn);
        }
    // 2^(p_h + p_l)
    i32 i = jz & 0x7FFFFFFF;
    k = (i >> 23) - 0x7F;
    n = 0;
    if (i > 0x3F000000)                     // |z| > 0.5: n = [z + 0.5]
        {
        n = jz + (0x00800000 >> (k + 1));
        k = ((n & 0x7FFFFFFF) >> 23) - 0x7F;
        float tz = xcF32FromBits((u32)(n & ~(0x007FFFFF >> k)));
        n = ((n & 0x007FFFFF) | 0x00800000) >> (23 - k);
        if (jz < 0)
            n = -n;
        p_h = p_h - tz;
        }
    float t = p_l + p_h;
    t = xcF32FromBits(xcF32Bits(t) & (u32)0xFFFF8000);
    u = t * 0.693145752f;
    v = (p_l - (t - p_h)) * 0.693147182f + t * 1.42860654e-06f;
    z = u + v;
    float w = v - (z - u);
    t = z * z;
    t1 = z - t * (0.166666672f + t * (-0.00277777785f + t * (6.61375598e-05f + t * (-1.6533902e-06f + t * 4.13813694e-08f))));
    r = (z * t1) / (t1 - 2.0f) - (w + z * w);
    z = 1.0f - (r - z);
    jz = (i32)xcF32Bits(z) + (i32)((u32)n << (u32)23);
    if ((jz >> 23) <= 0)                    // subnormal result
        return xcF32FromBits(xcF32Bits(xcSfDetScaleDown32(z, n)) | sn);
    return xcF32FromBits((u32)jz | sn);
    }

// ── double ───────────────────────────────────────────────────────────────

// exp(x): e_exp.c, as xcFdetExp with a degree-5 polynomial.
double xcFdetExp64(double x)
    {
    u64 bx = xcSf64Bits(x);
    u32 hx = (u32)(bx >> (u64)32);
    u32 xsb = hx >> (u32)31;
    hx = hx & (u32)0x7FFFFFFF;
    if (hx >= (u32)0x40862E42)              // |x| >= 709.78...
        {
        if (hx >= (u32)0x7FF00000)
            {
            if (((hx & (u32)0xFFFFF) | (u32)bx) != (u32)0)
                return xcSf64FromBits((u64)0x7FF8000000000000);
            return xsb == (u32)0 ? x : 0.0d;
            }
        if (x > 7.09782712893383973096e+02d)
            return xcSf64FromBits((u64)0x7FF0000000000000);
        if (x < -7.45133219101941108420e+02d)
            return 0.0d;
        }
    double hi = 0.0d;
    double lo = 0.0d;
    i32 k = 0;
    if (hx > (u32)0x3FD62E42)               // |x| > 0.5 ln2
        {
        if (hx < (u32)0x3FF0A2B2)           // and |x| < 1.5 ln2
            {
            if (xsb == (u32)0)
                {
                hi = x - 6.93147180369123816490e-01d;
                lo = 1.90821492927058770002e-10d;
                k = 1;
                }
            else
                {
                hi = x + 6.93147180369123816490e-01d;
                lo = -1.90821492927058770002e-10d;
                k = -1;
                }
            }
        else
            {
            k = (i32)(1.44269504088896338700e+00d * x + (xsb == (u32)0 ? 0.5d : -0.5d));
            double tk = (double)k;
            hi = x - tk * 6.93147180369123816490e-01d;     // exact
            lo = tk * 1.90821492927058770002e-10d;
            }
        x = hi - lo;
        }
    else if (hx < (u32)0x3E300000)          // |x| < 2^-28
        return 1.0d + x;
    double t = x * x;
    double c = x - t * (1.66666666666666019037e-01d + t * (-2.77777777770155933842e-03d
        + t * (6.61375632143793436117e-05d + t * (-1.65339022054652515390e-06d + t * 4.13813679705723846039e-08d))));
    if (k == 0)
        return 1.0d - ((x * c) / (c - 2.0d) - x);
    double y = 1.0d - ((lo - (x * c) / (2.0d - c)) - hi);
    if (k >= -1021)
        {
        if (k == 1024)
            return y * 2.0d * 8.98846567431157953865e+307d;
        return y * xcSf64FromBits((u64)(1023 + k) << (u64)52);
        }
    // a subnormal result: 2^(k + 1000) exactly, then one rounding
    return y * xcSf64FromBits((u64)(1023 + k + 1000) << (u64)52) * 9.33263618503218878990e-302d;
    }

// ln(x): e_log.c, as xcFdetLn with a degree-7 polynomial.
double xcFdetLn64(double x)
    {
    u64 bx = xcSf64Bits(x);
    i32 hx = (i32)(u32)(bx >> (u64)32);
    u32 lx = (u32)bx;
    i32 k = 0;
    if (hx < 0x00100000)                    // x < 2^-1022
        {
        if (((u32)(hx & 0x7FFFFFFF) | lx) == (u32)0)
            return xcSf64FromBits((u64)0xFFF0000000000000);
        if (hx < 0)
            return xcSf64FromBits((u64)0x7FF8000000000000);
        k = k - 54;                         // subnormal: scale up
        x = x * 1.80143985094819840000e+16d;
        bx = xcSf64Bits(x);
        hx = (i32)(u32)(bx >> (u64)32);
        }
    if (hx >= 0x7FF00000)
        return bx == (u64)0x7FF0000000000000 ? x : xcSf64FromBits((u64)0x7FF8000000000000);
    k = k + ((hx >> 20) - 1023);
    hx = hx & 0x000FFFFF;
    i32 i = (hx + 0x95F64) & 0x100000;
    double xn = xcSf64FromBits((bx & (u64)0xFFFFFFFF) | ((u64)(u32)(hx | (i ^ 0x3FF00000)) << (u64)32));
    k = k + (i >> 20);
    double f = xn - 1.0d;
    if ((0x000FFFFF & (2 + hx)) < 3)        // -2^-20 <= f < 2^-20
        {
        if (f == 0.0d)
            {
            if (k == 0)
                return 0.0d;
            double dk0 = (double)k;
            return dk0 * 6.93147180369123816490e-01d + dk0 * 1.90821492927058770002e-10d;
            }
        double R0 = (f * f) * (0.5d - 0.33333333333333333d * f);
        if (k == 0)
            return f - R0;
        double dk1 = (double)k;
        return dk1 * 6.93147180369123816490e-01d - ((R0 - dk1 * 1.90821492927058770002e-10d) - f);
        }
    double s = f / (2.0d + f);
    double dk = (double)k;
    double z = s * s;
    i32 i2 = hx - 0x6147A;
    double w = z * z;
    i32 j = 0x6B851 - hx;
    double t1 = w * (3.999999999940941908e-01d + w * (2.222219843214978396e-01d + w * 1.531383769920937332e-01d));
    double t2 = z * (6.666666666666735130e-01d + w * (2.857142874366239149e-01d + w * (1.818357216161805012e-01d + w * 1.479819860511658591e-01d)));
    i2 = i2 | j;
    double R = t2 + t1;
    if (i2 > 0)
        {
        double hfsq = (0.5d * f) * f;
        if (k == 0)
            return f - (hfsq - s * (hfsq + R));
        return dk * 6.93147180369123816490e-01d - ((hfsq - (s * (hfsq + R) + dk * 1.90821492927058770002e-10d)) - f);
        }
    if (k == 0)
        return f - s * (f - R);
    return dk * 6.93147180369123816490e-01d - ((s * (f - R) - dk * 1.90821492927058770002e-10d) - f);
    }

// exp(x) - 1 for 2 <= x < 44 (tanh's only use): s_expm1.c's path for that
// range, where 3 <= k <= 63.
double xcSfDetExpm1Big64(double x)
    {
    i32 k = (i32)(1.44269504088896338700e+00d * x + 0.5d);
    double tk = (double)k;
    double hi = x - tk * 6.93147180369123816490e-01d;     // exact
    double lo = tk * 1.90821492927058770002e-10d;
    double r = hi - lo;
    double c = (hi - r) - lo;
    double hfx = 0.5d * r;
    double hxs = r * hfx;
    double r1 = 1.0d + hxs * (-3.33333333333331316428e-02d + hxs * (1.58730158725481460165e-03d
        + hxs * (-7.93650757867487942473e-05d + hxs * (4.00821782732936239552e-06d + hxs * -2.01099218183624371326e-07d))));
    double t = 3.0d - r1 * hfx;
    double e = hxs * ((r1 - t) / (6.0d - r * t));
    double twopk = xcSf64FromBits((u64)(1023 + k) << (u64)52);
    e = r * (e - c) - c;
    e = e - hxs;
    double y = 0.0d;
    if (k > 56)
        {
        y = 1.0d - (e - r);
        y = y * twopk;
        return y - 1.0d;
        }
    if (k < 20)
        {
        double tm = xcSf64FromBits((u64)(u32)(0x3FF00000 - (0x200000 >> k)) << (u64)32);   // 1 - 2^-k
        y = tm - (e - r);
        }
    else
        {
        double tm = xcSf64FromBits((u64)(u32)((0x3FF - k) << 20) << (u64)32);            // 2^-k
        y = r - (e + tm);
        y = y + 1.0d;
        }
    return y * twopk;
    }

// tanh(x): as xcFdetTanh. x below 2^-28; x + x^3 P(x^2) below 0.55; a
// polynomial in x - 0.78125 to 1, its first-order term exact (Dekker's
// product); 1 - 2/(expm1(2|x|) + 2) to 22; then 1.
double xcFdetTanh64(double x)
    {
    u64 bx = xcSf64Bits(x);
    u64 ix = bx & (u64)0x7FFFFFFFFFFFFFFF;
    if (ix >= (u64)0x7FF0000000000000)
        {
        if (ix > (u64)0x7FF0000000000000)
            return xcSf64FromBits((u64)0x7FF8000000000000);
        return (bx >> (u64)63) == (u64)0 ? 1.0d : -1.0d;
        }
    if (ix < (u64)0x3E30000000000000)       // |x| < 2^-28
        return x;
    double ax = xcSf64FromBits(ix);
    double z = 0.0d;
    if (ix < (u64)0x3FE199999999999A)       // |x| < 0.55
        {
        double zz = ax * ax;
        double p = -0.3333333333333333256118665d + zz * (0.1333333333333271521707701d + zz * (-0.05396825396743443855397736d
            + zz * (0.02186948849368480257668654d + zz * (-0.00886323439819675403482947d + zz * (0.003592110383394379471345253d
            + zz * (-0.001455661865363053380695949d + zz * (0.0005889362156125193671770228d + zz * (-0.0002346351999150144661027038d
            + zz * (0.00008511384940603692698194921d + zz * -0.00002060323575671456754153698d)))))))));
        z = ax + ax * (zz * p);
        }
    else if (ix < (u64)0x3FF0000000000000)  // |x| < 1
        {
        double d = ax - 0.78125d;           // exact
        double q = -0.37443629418072683d + d * (0.053652968720481545d + d * (0.089753982723555129d + d * (-0.063797523150703764d
            + d * (0.0034480058318504848d + d * (0.018992344149421834d + d * (-0.010772397600420591d + d * (-0.00070190289300316319d
            + d * (0.0038570985926311414d + d * (-0.0017284394651137876d + d * (-0.00037993644899219123d + d * (0.00073119514034121567d
            + d * -0.00021542771502961849d)))))))))));
        // h1 d exactly (h1 = 0.5730376094579697 + 5.0025178444101925e-09 split)
        double p = 0.5730376094579697d * d;
        double cc = 134217729.0d * d;
        double dh = cc - (cc - d);
        double dl = d - dh;
        double e = (((0.5730376094579697d * dh - p) + 0.5730376094579697d * dl) + 5.0025178444101925e-09d * dh) + 5.0025178444101925e-09d * dl;
        double s = 0.65342358814134682d + p;
        double er = (0.65342358814134682d - s) + p;
        double tail = (((er + e) + 1.0150474227592203e-17d) + -3.9387876829792117e-17d * d) + d * (d * q);
        z = s + tail;
        }
    else if (ix < (u64)0x4036000000000000)  // |x| < 22
        {
        double t = xcSfDetExpm1Big64(2.0d * ax);
        z = 1.0d - 2.0d / (t + 2.0d);
        }
    else
        z = 1.0d;
    return (bx >> (u64)63) == (u64)0 ? z : -z;
    }

// pow(x, y): e_pow.c, as xcFdetPow.
double xcFdetPow64(double x, double y)
    {
    u64 bx = xcSf64Bits(x);
    u64 by = xcSf64Bits(y);
    i32 hx = (i32)(u32)(bx >> (u64)32);
    u32 lx = (u32)bx;
    i32 hy = (i32)(u32)(by >> (u64)32);
    u32 ly = (u32)by;
    i32 ix = hx & 0x7FFFFFFF;
    i32 iy = hy & 0x7FFFFFFF;
    if (((u32)iy | ly) == (u32)0)           // x^0 = 1
        return 1.0d;
    if (hx == 0x3FF00000 && lx == (u32)0)   // 1^y = 1, even for a NaN y
        return 1.0d;
    if (ix > 0x7FF00000 || (ix == 0x7FF00000 && lx != (u32)0) || iy > 0x7FF00000 || (iy == 0x7FF00000 && ly != (u32)0))
        return xcSf64FromBits((u64)0x7FF8000000000000);
    i32 yisint = 0;
    if (hx < 0)
        {
        if (iy >= 0x43400000)
            yisint = 2;
        else if (iy >= 0x3FF00000)
            {
            i32 ke = (iy >> 20) - 0x3FF;
            if (ke > 20)
                {
                u32 jy = ly >> (u32)(52 - ke);
                if ((jy << (u32)(52 - ke)) == ly)
                    yisint = 2 - (i32)(jy & (u32)1);
                }
            else if (ly == (u32)0)
                {
                i32 jy = iy >> (20 - ke);
                if ((jy << (20 - ke)) == iy)
                    yisint = 2 - (jy & 1);
                }
            }
        }
    if (ly == (u32)0)
        {
        if (iy == 0x7FF00000)               // y is +-inf
            {
            if (((ix - 0x3FF00000) | (i32)lx) == 0)
                return 1.0d;                // (-1)^+-inf = 1
            if (ix >= 0x3FF00000)
                return hy >= 0 ? y : 0.0d;  // (|x| > 1)^+-inf = inf, 0
            return hy < 0 ? -y : 0.0d;      // (|x| < 1)^-+inf = inf, 0
            }
        if (iy == 0x3FF00000)               // y is +-1
            return hy < 0 ? 1.0d / x : x;
        if (hy == 0x40000000)               // y is 2
            return x * x;
        }
    if (lx == (u32)0 && (ix == 0x7FF00000 || ix == 0 || ix == 0x3FF00000))
        {
        // x is +-0, +-inf, +-1: |x|^y is |x|, or 1/|x| for y < 0.
        u64 zb = (u64)(u32)ix << (u64)32;
        if (hy < 0)
            zb = ix == 0 ? (u64)0x7FF0000000000000 : (ix == 0x7FF00000 ? (u64)0 : (u64)0x3FF0000000000000);
        if (hx < 0)
            {
            if (((ix - 0x3FF00000) | yisint) == 0)
                return xcSf64FromBits((u64)0x7FF8000000000000);   // (-1)^non-integer
            if (yisint == 1)
                zb = zb | (u64)0x8000000000000000;                 // (x < 0)^odd
            }
        return xcSf64FromBits(zb);
        }
    i32 n = (i32)(((u32)hx >> (u32)31) - (u32)1);
    if ((n | yisint) == 0)                  // (x < 0)^non-integer is NaN
        return xcSf64FromBits((u64)0x7FF8000000000000);
    u64 sn = ((n | (yisint - 1)) == 0) ? (u64)0x8000000000000000 : (u64)0;
    if (iy > 0x41E00000)                    // |y| > 2^31
        {
        if (iy > 0x43F00000)                // |y| > 2^64: certain overflow or underflow
            {
            if (ix <= 0x3FEFFFFF)
                return xcSf64FromBits(hy < 0 ? (u64)0x7FF0000000000000 : (u64)0);
            if (ix >= 0x3FF00000)
                return xcSf64FromBits(hy > 0 ? (u64)0x7FF0000000000000 : (u64)0);
            }
        // |y ln x| > 1024 for x below 1 - 2^-21 or from 1 + 2^-20
        if (ix < 0x3FEFFFFF)
            return xcSf64FromBits(sn | (hy < 0 ? (u64)0x7FF0000000000000 : (u64)0));
        if (ix > 0x3FF00000)
            return xcSf64FromBits(sn | (hy > 0 ? (u64)0x7FF0000000000000 : (u64)0));
        }
    double ax = xcSf64FromBits(bx & (u64)0x7FFFFFFFFFFFFFFF);
    n = 0;
    if (ix < 0x00100000)                    // subnormal x: scale up
        {
        ax = ax * 9007199254740992.0d;
        n = n - 53;
        ix = (i32)(u32)(xcSf64Bits(ax) >> (u64)32);
        }
    n = n + ((ix >> 20) - 0x3FF);
    i32 j = ix & 0x000FFFFF;
    ix = j | 0x3FF00000;                    // |x| normalised to [1, 2)
    i32 k = 0;
    if (j <= 0x3988E)                       // |x| < sqrt(3/2)
        k = 0;
    else if (j < 0xBB67A)                   // |x| < sqrt(3)
        k = 1;
    else
        {
        k = 0;
        n = n + 1;
        ix = ix - 0x00100000;
        }
    ax = xcSf64FromBits((xcSf64Bits(ax) & (u64)0xFFFFFFFF) | ((u64)(u32)ix << (u64)32));
    double bp = k == 0 ? 1.0d : 1.5d;
    double dp_h = k == 0 ? 0.0d : 5.84962487220764160156e-01d;
    double dp_l = k == 0 ? 0.0d : 1.35003920212974897128e-08d;
    // ss = s_h + s_l = (x - 1)/(x + 1) or (x - 1.5)/(x + 1.5)
    double u = ax - bp;
    double v = 1.0d / (ax + bp);
    double ss = u * v;
    double s_h = xcSf64FromBits(xcSf64Bits(ss) & (u64)0xFFFFFFFF00000000);
    double t_h = xcSf64FromBits((u64)(u32)(((ix >> 1) | 0x20000000) + 0x00080000 + (k << 18)) << (u64)32);
    double t_l = ax - (t_h - bp);
    double s_l = v * ((u - s_h * t_h) - s_h * t_l);
    // log(ax)
    double s2 = ss * ss;
    double r = (s2 * s2) * (5.99999999999994648725e-01d + s2 * (4.28571428578550184252e-01d + s2 * (3.33333329818377432918e-01d
        + s2 * (2.72728123808534006489e-01d + s2 * (2.30660745775561754067e-01d + s2 * 2.06975017800338417784e-01d)))));
    r = r + s_l * (s_h + ss);
    s2 = s_h * s_h;
    t_h = (3.0d + s2) + r;
    t_h = xcSf64FromBits(xcSf64Bits(t_h) & (u64)0xFFFFFFFF00000000);
    t_l = r - ((t_h - 3.0d) - s2);
    // u + v = ss (1 + ...)
    u = s_h * t_h;
    v = s_l * t_h + t_l * ss;
    // 2/(3 log2) (ss + ...)
    double p_h = u + v;
    p_h = xcSf64FromBits(xcSf64Bits(p_h) & (u64)0xFFFFFFFF00000000);
    double p_l = v - (p_h - u);
    double z_h = 9.61796700954437255859e-01d * p_h;          // cp_h + cp_l = 2/(3 ln2)
    double z_l = (-7.02846165095275826516e-09d * p_h + p_l * 9.61796693925975554329e-01d) + dp_l;
    // log2(ax) = (ss + ...) 2/(3 ln2) = n + dp_h + z_h + z_l
    double tn = (double)n;
    double t1 = ((z_h + z_l) + dp_h) + tn;
    t1 = xcSf64FromBits(xcSf64Bits(t1) & (u64)0xFFFFFFFF00000000);
    double t2 = z_l - (((t1 - tn) - dp_h) - z_h);
    // (y1 + y2) (t1 + t2)
    double y1 = xcSf64FromBits(by & (u64)0xFFFFFFFF00000000);
    p_l = (y - y1) * t1 + y * t2;
    p_h = y1 * t1;
    double z = p_l + p_h;
    u64 bz = xcSf64Bits(z);
    i32 jz = (i32)(u32)(bz >> (u64)32);
    u32 iz = (u32)bz;
    if (jz >= 0x40900000)                   // z >= 1024
        {
        if (((jz - 0x40900000) | (i32)iz) != 0)
            return xcSf64FromBits(sn | (u64)0x7FF0000000000000);
        if (p_l + 8.0085662595372944372e-17d > z - p_h)
            return xcSf64FromBits(sn | (u64)0x7FF0000000000000);
        }
    else if ((jz & 0x7FFFFFFF) >= 0x4090CC00)    // z <= -1075
        {
        if ((((u32)jz - (u32)0xC090CC00) | iz) != (u32)0)
            return xcSf64FromBits(sn);      // z < -1075
        if (p_l <= z - p_h)
            return xcSf64FromBits(sn);
        }
    // 2^(p_h + p_l)
    i32 i = jz & 0x7FFFFFFF;
    k = (i >> 20) - 0x3FF;
    n = 0;
    if (i > 0x3FE00000)                     // |z| > 0.5: n = [z + 0.5]
        {
        n = jz + (0x00100000 >> (k + 1));
        k = ((n & 0x7FFFFFFF) >> 20) - 0x3FF;
        double tz = xcSf64FromBits((u64)(u32)(n & ~(0x000FFFFF >> k)) << (u64)32);
        n = ((n & 0x000FFFFF) | 0x00100000) >> (20 - k);
        if (jz < 0)
            n = -n;
        p_h = p_h - tz;
        }
    double t = p_l + p_h;
    t = xcSf64FromBits(xcSf64Bits(t) & (u64)0xFFFFFFFF00000000);
    u = t * 6.93147182464599609375e-01d;
    v = (p_l - (t - p_h)) * 6.93147180559945286227e-01d + t * -1.90465429995776804525e-09d;
    z = u + v;
    double w = v - (z - u);
    t = z * z;
    t1 = z - t * (1.66666666666666019037e-01d + t * (-2.77777777770155933842e-03d + t * (6.61375632143793436117e-05d
        + t * (-1.65339022054652515390e-06d + t * 4.13813679705723846039e-08d))));
    r = (z * t1) / (t1 - 2.0d) - (w + z * w);
    z = 1.0d - (r - z);
    bz = xcSf64Bits(z);
    jz = (i32)(u32)(bz >> (u64)32) + (i32)((u32)n << (u32)20);
    if ((jz >> 20) <= 0)
        {
        // a subnormal result: z 2^(n + 1000) exactly, then one rounding
        z = z * xcSf64FromBits((u64)(1023 + n + 1000) << (u64)52) * 9.33263618503218878990e-302d;
        return xcSf64FromBits(xcSf64Bits(z) | sn);
        }
    return xcSf64FromBits(((u64)(u32)jz << (u64)32) | (bz & (u64)0xFFFFFFFF) | sn);
    }
// ── sin, cos, atan, atan2 (#2145) ────────────────────────────────────────
//
// The deterministic routines of #2145: float sin, cos, atan and atan2, and
// double sin, cos, atan and atan2. The polynomials, edge cases and quadrant
// logic are FreeBSD msun's (fdlibm): s_sinf.c / s_cosf.c / k_sinf.c /
// k_cosf.c / s_atanf.c / e_atan2f.c for float, and s_sin.c / s_cos.c /
// k_sin.c / k_cos.c / e_rem_pio2.c / k_rem_pio2.c / s_atan.c / e_atan2.c
// for double, ported to xc. The changes:
//   - float sin and cos: the kernels carry their rounding errors in Dekker
//     products and TwoSum and round once; the medium range reduces with
//     pio2_1 + pio2_1t and again with pio2_2 + pio2_2t when more than 16
//     bits are lost; arguments above 2^7 (pi/2) reduce with an exact
//     96-bit integer Payne-Hanek (the 2/pi words held in 32-bit integers),
//     because fdlibm's prec = 2 float reduction loses accuracy for large
//     arguments;
//   - atan and atan2, both precisions: the octant quotient is divided into
//     a rounded quotient and its residual (computed from the normalised
//     operands in integer bits), and the polynomial and final sum are
//     evaluated with Dekker products and TwoSum, rounding once; fdlibm's
//     last divisions and additions reach 1.5 ulp in atan2;
//   - a NaN result is the canonical quiet NaN, and the float routines keep
//     subnormal inputs out of arithmetic, as the routines above do.
//
// The tables are read-only and under 1 KB: eight 32-bit words of 2/pi for
// the float Payne-Hanek reduction and 66 24-bit words of 2/pi for the double
// one.

// 2/pi in eight 32-bit words for the float Payne-Hanek reduction of large
// arguments: word k holds bits 32k+1 .. 32k+32 after the binary point.
u32 xcSfDetTwoOverPi32[8] = {
    (u32)0xA2F9836E, (u32)0x4E441529, (u32)0xFC2757D1, (u32)0xF534DDC0,
    (u32)0xDB629599, (u32)0x3C439041, (u32)0xFE5163AB, (u32)0xDEBBC561,
    };

// The 2/pi table for the double Payne-Hanek kernel: 66 24-bit words of 2/pi.
u32 xcSfDetTwoOverPi64[66] = {
    (u32)0xA2F983, (u32)0x6E4E44, (u32)0x1529FC, (u32)0x2757D1, (u32)0xF534DD, (u32)0xC0DB62,
    (u32)0x95993C, (u32)0x439041, (u32)0xFE5163, (u32)0xABDEBB, (u32)0xC561B7, (u32)0x246E3A,
    (u32)0x424DD2, (u32)0xE00649, (u32)0x2EEA09, (u32)0xD1921C, (u32)0xFE1DEB, (u32)0x1CB129,
    (u32)0xA73EE8, (u32)0x8235F5, (u32)0x2EBB44, (u32)0x84E99C, (u32)0x7026B4, (u32)0x5F7E41,
    (u32)0x3991D6, (u32)0x398353, (u32)0x39F49C, (u32)0x845F8B, (u32)0xBDF928, (u32)0x3B1FF8,
    (u32)0x97FFDE, (u32)0x05980F, (u32)0xEF2F11, (u32)0x8B5A0A, (u32)0x6D1F6D, (u32)0x367ECF,
    (u32)0x27CB09, (u32)0xB74F46, (u32)0x3F669E, (u32)0x5FEA2D, (u32)0x7527BA, (u32)0xC7EBE5,
    (u32)0xF17B3D, (u32)0x0739F7, (u32)0x8A5292, (u32)0xEA6BFB, (u32)0x5FB11F, (u32)0x8D5D08,
    (u32)0x560330, (u32)0x46FC7B, (u32)0x6BABF0, (u32)0xCFBC20, (u32)0x9AF436, (u32)0x1DA9E3,
    (u32)0x91615E, (u32)0xE61B08, (u32)0x659985, (u32)0x5F14A0, (u32)0x68408D, (u32)0xFFD880,
    (u32)0x4D7327, (u32)0x310606, (u32)0x1556CA, (u32)0x73A8C9, (u32)0x60E27B, (u32)0xC08C6B,
    };

// PIo2 words 0..4 of k_rem_pio2.c (the prec = 1 kernel uses no more): a
// function returning double literals, so the CUDA helper needs no table of
// doubles (a GPU helper's read-only tables are 32-bit integers or floats).
double xcSfDetPio2Word64(i32 k)
    {
    if (k == 0)
        return 1.57079625129699707031e+00d;
    if (k == 1)
        return 7.54978941586159635335e-08d;
    if (k == 2)
        return 5.39030252995776476554e-15d;
    if (k == 3)
        return 3.28200341580791294123e-22d;
    return 1.27065575308067607349e-29d;
    }

// -x by its sign bit: a negation of a subnormal or zero is a bit flip, not
// arithmetic a GPU might flush.
float xcSfDetNeg32(float x)
    {
    return xcF32FromBits(xcF32Bits(x) ^ (u32)0x80000000);
    }

// Low 32 bits of a * b, in 8-bit schoolbook (32-bit integers only).
u32 xcSfDetMulLo32(u32 a, u32 b)
    {
    u32 a0 = a & (u32)0xFF;
    u32 a1 = (a >> (u32)8) & (u32)0xFF;
    u32 a2 = (a >> (u32)16) & (u32)0xFF;
    u32 a3 = a >> (u32)24;
    u32 b0 = b & (u32)0xFF;
    u32 b1 = (b >> (u32)8) & (u32)0xFF;
    u32 b2 = (b >> (u32)16) & (u32)0xFF;
    u32 b3 = b >> (u32)24;
    u32 c = a0 * b0;
    u32 r0 = c & (u32)0xFF;
    c = c >> (u32)8;
    c = c + (a0 * b1 + a1 * b0);
    u32 r1 = c & (u32)0xFF;
    c = c >> (u32)8;
    c = c + (a0 * b2 + a1 * b1 + a2 * b0);
    u32 r2 = c & (u32)0xFF;
    c = c >> (u32)8;
    c = c + (a0 * b3 + a1 * b2 + a2 * b1 + a3 * b0);
    u32 r3 = c & (u32)0xFF;
    return r0 | (r1 << (u32)8) | (r2 << (u32)16) | (r3 << (u32)24);
    }

// High 32 bits of a * b, in 8-bit schoolbook (32-bit integers only).
u32 xcSfDetMulHi32(u32 a, u32 b)
    {
    u32 a0 = a & (u32)0xFF;
    u32 a1 = (a >> (u32)8) & (u32)0xFF;
    u32 a2 = (a >> (u32)16) & (u32)0xFF;
    u32 a3 = a >> (u32)24;
    u32 b0 = b & (u32)0xFF;
    u32 b1 = (b >> (u32)8) & (u32)0xFF;
    u32 b2 = (b >> (u32)16) & (u32)0xFF;
    u32 b3 = b >> (u32)24;
    u32 c = a0 * b0;
    c = c >> (u32)8;
    c = c + (a0 * b1 + a1 * b0);
    c = c >> (u32)8;
    c = c + (a0 * b2 + a1 * b1 + a2 * b0);
    c = c >> (u32)8;
    c = c + (a0 * b3 + a1 * b2 + a2 * b1 + a3 * b0);
    c = c >> (u32)8;
    c = c + (a1 * b3 + a2 * b2 + a3 * b1);
    u32 r4 = c & (u32)0xFF;
    c = c >> (u32)8;
    c = c + (a2 * b3 + a3 * b2);
    u32 r5 = c & (u32)0xFF;
    c = c >> (u32)8;
    c = c + (a3 * b3);
    u32 r6 = c & (u32)0xFF;
    u32 r7 = c >> (u32)8;
    return r4 | (r5 << (u32)8) | (r6 << (u32)16) | (r7 << (u32)24);
    }

// A fixed-point fraction a*2^-32 + b*2^-64 + c*2^-96 (0 < value <= 1), to
// the nearest float (round to nearest even; zero for zero).
float xcSfDetFp96ToFloat(u32 a, u32 b, u32 c)
    {
    if ((a | b | c) == (u32)0)
        return 0.0f;
    u32 A;
    u32 B;
    u32 C;
    i32 E;
    if (a != (u32)0)
        {
        u32 sh = xcSfClz(a);
        E = (i32)126 - (i32)sh;
        if (sh == (u32)0)
            {
            A = a;
            B = b;
            C = c;
            }
        else
            {
            A = (a << sh) | (b >> ((u32)32 - sh));
            B = (b << sh) | (c >> ((u32)32 - sh));
            C = c << sh;
            }
        }
    else if (b != (u32)0)
        {
        u32 sh = xcSfClz(b);
        E = (i32)94 - (i32)sh;
        if (sh == (u32)0)
            {
            A = b;
            B = c;
            C = (u32)0;
            }
        else
            {
            A = (b << sh) | (c >> ((u32)32 - sh));
            B = c << sh;
            C = (u32)0;
            }
        }
    else
        {
        u32 sh = xcSfClz(c);
        E = (i32)62 - (i32)sh;
        A = c << sh;
        B = (u32)0;
        C = (u32)0;
        }
    u32 mant = A >> (u32)8;
    u32 low = A & (u32)0xFF;
    u32 sticky = (low & (u32)0x7F) | B | C;
    if ((low & (u32)0x80) != (u32)0 && (sticky != (u32)0 || (mant & (u32)1) != (u32)0))
        mant = mant + (u32)1;
    if (mant >= (u32)0x1000000)
        {
        mant = (u32)0x800000;
        E = E + (i32)1;
        }
    return xcF32FromBits(((u32)E << (u32)23) | (mant & (u32)0x7FFFFF));
    }

// y * 2^n for a finite float, rounded to nearest even.
float xcSfDetScalbn32(float x, i32 n)
    {
    u32 b = xcF32Bits(x);
    u32 sign = b & (u32)0x80000000;
    u32 ab = b & (u32)0x7FFFFFFF;
    if (ab == (u32)0 || ab >= (u32)0x7F800000)
        return x;
    i32 ex = (i32)(ab >> (u32)23);
    u32 mant = ab & (u32)0x7FFFFF;
    if (ex == (i32)0)
        {
        // subnormal: normalised in integer bits
        u32 t = ab;
        i32 sh = (i32)0;
        while ((t & (u32)0x800000) == (u32)0)
            {
            t = t << (u32)1;
            sh = sh + (i32)1;
            }
        ex = (i32)1 - sh;
        mant = t & (u32)0x7FFFFF;
        }
    i32 e = ex + n;
    if (e >= (i32)255)
        return xcF32FromBits(sign | (u32)0x7F800000);
    if (e >= (i32)1)
        return xcF32FromBits(sign | ((u32)e << (u32)23) | mant);
    // subnormal result: one rounding from the bits
    float m = xcF32FromBits((u32)0x3F800000 | mant);
    float r = xcSfDetScaleDown32(m, e - (i32)127);
    return xcF32FromBits(sign | xcF32Bits(r));
    }

// y * 2^n for a finite double, rounded to nearest even.
double xcSfDetScalbn64(double x, i32 n)
    {
    u64 b = xcSf64Bits(x);
    u64 sign = b & (u64)0x8000000000000000;
    u64 ab = b & (u64)0x7FFFFFFFFFFFFFFF;
    if (ab == (u64)0 || ab >= (u64)0x7FF0000000000000)
        return x;
    i32 ex = (i32)(ab >> (u64)52);
    u64 mant = ab & (u64)0xFFFFFFFFFFFFF;
    if (ex == (i32)0)
        {
        u64 t = ab;
        i32 sh = (i32)0;
        while ((t & (u64)0x10000000000000) == (u64)0)
            {
            t = t << (u64)1;
            sh = sh + (i32)1;
            }
        ex = (i32)1 - sh;
        mant = t & (u64)0xFFFFFFFFFFFFF;
        }
    i32 e = ex + n;
    if (e >= (i32)2047)
        return xcSf64FromBits(sign | (u64)0x7FF0000000000000);
    if (e >= (i32)1)
        return xcSf64FromBits(sign | ((u64)e << (u64)52) | mant);
    // subnormal result: 2^(e - 1023) from the bits, one rounding
    i32 k = e - (i32)1023;
    if (k < (i32)-1075)
        return xcSf64FromBits(sign);
    double m = xcSf64FromBits((u64)0x3FF0000000000000 | mant);
    double r = m * xcSf64FromBits((u64)(1023 + k + 1000) << (u64)52) * 9.33263618503218878990e-302d;
    return xcSf64FromBits(sign | xcSf64Bits(r));
    }

// floor(v) for |v| < 2^52 (the Payne-Hanek kernel's argument).
double xcSfDetFloor64(double v)
    {
    if (v >= 4503599627370496.0d || v <= -4503599627370496.0d)
        return v;
    i64 t = (i64)v;
    double d = (double)t;
    if (d > v)
        d = d - 1.0d;
    return d;
    }

// __kernel_sinf: sine on |x| <= pi/4, y its tail (iy = 0 when y is 0):
// fdlibm's k_sinf.c. Its own rounding errors stay under 0.8 ulp.
float xcSfDetKernelSin32(float x, float y, i32 iy)
    {
    u32 ix = xcF32Bits(x) & (u32)0x7FFFFFFF;
    if (ix < (u32)0x32000000)               // |x| < 2^-27: sin(x) = x
        return x;
    float z = x * x;
    float v = z * x;
    float r = 8.3333337680e-03f + z * (-1.9841270114e-04f + z * (2.7557314297e-06f + z * (-2.5050759689e-08f + z * 1.5896910177e-10f)));
    if (iy == 0)
        return x + v * (-1.6666667163e-01f + z * r);
    return x - ((z * (0.5f * y - v * r) - y) - v * (-1.6666667163e-01f));
    }

// __kernel_cosf: cosine on |x| <= pi/4, y its tail. The 1 - z/2 sum and
// z^2 * r are carried in error terms and rounded once: fdlibm's
// __kernel_cosf (1.3 ulp) without its last two rounding losses (0.76 ulp).
float xcSfDetKernelCos32(float x, float y)
    {
    u32 ix = xcF32Bits(x) & (u32)0x7FFFFFFF;
    if (ix < (u32)0x32000000)               // |x| < 2^-27: cos(x) = 1
        return 1.0f;
    float z = x * x;
    float w = z * z;
    float r = 4.1666667908e-02f + z * (-1.3888889225e-03f + z * (2.4801587642e-05f + z * (-2.7557314297e-07f + z * (2.0875723372e-09f + z * (-1.1359647598e-11f)))));
    float t = w * r;
    float u = -0.5f * z;
    float s = 1.0f + u;
    float e1 = u - (s - 1.0f);
    float s2 = s + t;
    float e2 = t - (s2 - s);
    return s2 + ((e1 + e2) - x * y);
    }

// sin(x) (wantCos = 0) or cos(x) (wantCos = 1): s_sinf.c / s_cosf.c with
// __ieee754_rem_pio2f's range reduction and the kernels above.
// The large-argument path (|x| > 2^7 (pi/2)) is an exact 96-bit Payne-Hanek
// in 32-bit integers: w = |x| * 2/pi in fixed point, then the fraction
// times pi/2 to 96 bits, rounded to y0 and its tail y1.
// Large-argument sin/cos for float: exact 96-bit Payne-Hanek reduction in
// 32-bit integers. Kept out of xcSfDetSinCos32 so the common path needs no
// integer arrays and a smaller frame.
float xcSfDetSinCosLarge32(float x, i32 wantCos)
    {
    u32 hx = xcF32Bits(x);
    u32 ix = hx & (u32)0x7FFFFFFF;
    float y0 = 0.0f;
    float y1 = 0.0f;
    i32 n = 0;
    // w = |x| * 2/pi in fixed point: x's 24-bit mantissa against the
    // eight 32-bit words of 2/pi. Limbs L[4] hold bits 0..31, L[3]
    // bits -1..-32, down to L[0] bits -128..-97.
    u32 mx = (ix & (u32)0x7FFFFF) | (u32)0x800000;
    i32 e = (i32)(ix >> (u32)23) - (i32)150;
    i32 q = e >> 5;
    i32 r0 = e - (q << 5);
    u32 L[9];
    i32 i = 0;
    while (i < 9)
        {
        L[i] = (u32)0;
        i = i + 1;
        }
    i32 k = 0;
    while (k < 8)
        {
        u32 tk = xcSfDetTwoOverPi32[k];
        u32 lo = xcSfDetMulLo32(mx, tk);
        u32 hi = xcSfDetMulHi32(mx, tk);
        u32 v[3];
        v[0] = lo << r0;
        if (r0 == (i32)0)
            {
            v[1] = hi;
            v[2] = (u32)0;
            }
        else
            {
            v[1] = (lo >> (32 - r0)) | (hi << r0);
            v[2] = hi >> (32 - r0);
            }
        i32 idx = q - k - 1 + 4;
        u32 carry = (u32)0;
        i32 m = 0;
        while (m < 3)
            {
            if (idx >= 0 && idx < 9)
                {
                u32 t = L[idx] + v[m];
                u32 c1 = t < L[idx] ? (u32)1 : (u32)0;
                u32 t2 = t + carry;
                u32 c2 = t2 < t ? (u32)1 : (u32)0;
                L[idx] = t2;
                carry = c1 + c2;
                }
            idx = idx + 1;
            m = m + 1;
            }
        while (carry != (u32)0 && idx < 9)
            {
            u32 t = L[idx] + (u32)1;
            carry = t == (u32)0 ? (u32)1 : (u32)0;
            L[idx] = t;
            idx = idx + 1;
            }
        k = k + 1;
        }
    // f = frac(w) in [-0.5, 0.5): magnitude limbs f1, f2, f3
    u32 f1;
    u32 f2;
    u32 f3;
    i32 neg = 0;
    if ((L[3] >> (u32)31) != (u32)0)
        {
        neg = 1;
        u32 m0 = (~L[0]) + (u32)1;
        u32 c = m0 == (u32)0 ? (u32)1 : (u32)0;
        u32 m1 = (~L[1]) + c;
        c = c != (u32)0 && m1 == (u32)0 ? (u32)1 : (u32)0;
        u32 m2 = (~L[2]) + c;
        c = c != (u32)0 && m2 == (u32)0 ? (u32)1 : (u32)0;
        u32 m3 = (~L[3]) + c;
        f1 = m3;
        f2 = m2;
        f3 = m1;
        }
    else
        {
        f1 = L[3];
        f2 = L[2];
        f3 = L[1];
        }
    n = (i32)((L[4] + (neg != 0 ? (u32)1 : (u32)0)) & (u32)3);
    // R = |f| * pi/2 in 96-bit fixed point (pi/2 = 1 + P1 2^-32 + ...)
    u32 p1 = (u32)0x921FB544;
    u32 p2 = (u32)0x42D18469;
    u32 p3 = (u32)0x898CC517;
    u32 hi11 = xcSfDetMulHi32(f1, p1);
    u32 lo11 = xcSfDetMulLo32(f1, p1);
    u32 hi12 = xcSfDetMulHi32(f1, p2);
    u32 lo12 = xcSfDetMulLo32(f1, p2);
    u32 hi21 = xcSfDetMulHi32(f2, p1);
    u32 lo21 = xcSfDetMulLo32(f2, p1);
    u32 hi13 = xcSfDetMulHi32(f1, p3);
    u32 hi22 = xcSfDetMulHi32(f2, p2);
    u32 hi31 = xcSfDetMulHi32(f3, p1);
    u32 r3 = f3;
    u32 c3 = (u32)0;
    u32 t = r3 + lo12;
    c3 = c3 + (t < r3 ? (u32)1 : (u32)0);
    r3 = t;
    t = r3 + lo21;
    c3 = c3 + (t < r3 ? (u32)1 : (u32)0);
    r3 = t;
    t = r3 + hi13;
    c3 = c3 + (t < r3 ? (u32)1 : (u32)0);
    r3 = t;
    t = r3 + hi22;
    c3 = c3 + (t < r3 ? (u32)1 : (u32)0);
    r3 = t;
    t = r3 + hi31;
    c3 = c3 + (t < r3 ? (u32)1 : (u32)0);
    r3 = t;
    u32 r2 = f2;
    u32 c2 = (u32)0;
    t = r2 + lo11;
    c2 = c2 + (t < r2 ? (u32)1 : (u32)0);
    r2 = t;
    t = r2 + hi12;
    c2 = c2 + (t < r2 ? (u32)1 : (u32)0);
    r2 = t;
    t = r2 + hi21;
    c2 = c2 + (t < r2 ? (u32)1 : (u32)0);
    r2 = t;
    t = r2 + c3;
    c2 = c2 + (t < r2 ? (u32)1 : (u32)0);
    r2 = t;
    u32 r1 = f1;
    u32 c1 = (u32)0;
    t = r1 + hi11;
    c1 = c1 + (t < r1 ? (u32)1 : (u32)0);
    r1 = t;
    t = r1 + c2;
    c1 = c1 + (t < r1 ? (u32)1 : (u32)0);
    r1 = t;
    // y0 = nearest float to R; y1 = nearest float to R - y0
    float y0a = xcSfDetFp96ToFloat(r1, r2, r3);
    u32 yb = xcF32Bits(y0a) & (u32)0x7FFFFFFF;
    i32 Ey = (i32)(yb >> (u32)23);
    u32 my = (yb & (u32)0x7FFFFF) | (u32)0x800000;
    u32 q1 = (u32)0;
    u32 q2 = (u32)0;
    u32 q3 = (u32)0;
    i32 sh = Ey - (i32)54;
    if (sh >= (i32)0)
        {
        if (sh < (i32)32)
            {
            q3 = my << sh;
            q2 = sh == (i32)0 ? (u32)0 : (my >> (32 - sh));
            }
        else if (sh < (i32)64)
            {
            if (sh == (i32)32)
                q2 = my;
            else
                {
                q2 = my << (sh - (i32)32);
                q1 = my >> (64 - sh);
                }
            }
        else
            q1 = my << (sh - (i32)64);
        }
    else
        q3 = my >> (-sh);
    u32 d3 = r3 - q3;
    u32 bw = r3 < q3 ? (u32)1 : (u32)0;
    u32 d2 = r2 - q2;
    u32 bw2 = r2 < q2 ? (u32)1 : (u32)0;
    u32 d2s = d2 - bw;
    if (d2 < bw)
        bw2 = bw2 + (u32)1;
    u32 d1 = r1 - q1;
    u32 bw1 = r1 < q1 ? (u32)1 : (u32)0;
    u32 d1s = d1 - bw2;
    if (d1 < bw2)
        bw1 = bw1 + (u32)1;
    i32 dneg = 0;
    if (bw1 != (u32)0)
        {
        dneg = 1;
        d3 = (~d3) + (u32)1;
        u32 c = d3 == (u32)0 ? (u32)1 : (u32)0;
        d2s = (~d2s) + c;
        c = c != (u32)0 && d2s == (u32)0 ? (u32)1 : (u32)0;
        d1s = (~d1s) + c;
        }
    float y1a = xcSfDetFp96ToFloat(d1s, d2s, d3);
    u32 y0b = xcF32Bits(y0a);
    u32 y1b = xcF32Bits(y1a);
    if (neg != 0)
        y0b = y0b ^ (u32)0x80000000;
    if ((neg != 0) != (dneg != 0))
        y1b = y1b ^ (u32)0x80000000;
    y0 = xcF32FromBits(y0b);
    y1 = xcF32FromBits(y1b);
    if ((hx >> (u32)31) != (u32)0)
        {
        y0 = xcSfDetNeg32(y0);
        y1 = xcSfDetNeg32(y1);
        n = -n;
        }
    if ((n & 3) == 0)
        {
        if (wantCos == 0)
            return xcSfDetKernelSin32(y0, y1, 1);
        return xcSfDetKernelCos32(y0, y1);
        }
    if ((n & 3) == 1)
        {
        if (wantCos == 0)
            return xcSfDetKernelCos32(y0, y1);
        return xcSfDetNeg32(xcSfDetKernelSin32(y0, y1, 1));
        }
    if ((n & 3) == 2)
        {
        if (wantCos == 0)
            return xcSfDetNeg32(xcSfDetKernelSin32(y0, y1, 1));
        return xcSfDetNeg32(xcSfDetKernelCos32(y0, y1));
        }
    if (wantCos == 0)
        return xcSfDetNeg32(xcSfDetKernelCos32(y0, y1));
    return xcSfDetKernelSin32(y0, y1, 1);
    }

float xcSfDetSinCos32(float x, i32 wantCos)
    {
    u32 hx = xcF32Bits(x);
    u32 ix = hx & (u32)0x7FFFFFFF;
    if (ix <= (u32)0x3F490FD8)              // |x| ~<= pi/4
        {
        if (wantCos == 0)
            return xcSfDetKernelSin32(x, 0.0f, 0);
        return xcSfDetKernelCos32(x, 0.0f);
        }
    if (ix >= (u32)0x7F800000)              // inf or NaN
        return xcF32FromBits((u32)0x7FC00000);
    if (ix > (u32)0x43490F80)               // |x| > ~2^7 (pi/2): large
        return xcSfDetSinCosLarge32(x, wantCos);
    float y0 = 0.0f;
    float y1 = 0.0f;
    i32 n = 0;
    float t = xcF32FromBits(ix);
    n = (i32)(t * 6.3661980629e-01f + 5.0000000000e-01f);
    float fn = (float)n;
    float r = t - fn * 1.5707855225f;   // pio2_1
    float w = fn * 1.0804334124e-05f;   // pio2_1t
    float y0m = r - w;
    // Bits lost in r - w: when more than 16 are gone, pio2_1 +
    // pio2_1t (accurate to 1.7e-13) leaves too much error for 1 ulp,
    // so reduce again with pio2_2 + pio2_2t (accurate to 6e-18).
    i32 j = (i32)(ix >> (u32)23);
    u32 high = xcF32Bits(y0m);
    i32 i = j - (i32)((high >> (u32)23) & (u32)0xFF);
    if (i > 16)
        {
        t = r;
        w = fn * 1.0804273188e-05f;     // pio2_2
        r = t - w;
        w = fn * 6.0770999344e-11f - ((t - r) - w);     // pio2_2t
        y0m = r - w;
        }
    y0 = y0m;
    y1 = (r - y0) - w;
    if ((hx >> (u32)31) != (u32)0)
        {
        y0 = xcSfDetNeg32(y0);
        y1 = xcSfDetNeg32(y1);
        n = -n;
        }
    if ((n & 3) == 0)
        {
        if (wantCos == 0)
            return xcSfDetKernelSin32(y0, y1, 1);
        return xcSfDetKernelCos32(y0, y1);
        }
    if ((n & 3) == 1)
        {
        if (wantCos == 0)
            return xcSfDetKernelCos32(y0, y1);
        return xcSfDetNeg32(xcSfDetKernelSin32(y0, y1, 1));
        }
    if ((n & 3) == 2)
        {
        if (wantCos == 0)
            return xcSfDetNeg32(xcSfDetKernelSin32(y0, y1, 1));
        return xcSfDetNeg32(xcSfDetKernelCos32(y0, y1));
        }
    if (wantCos == 0)
        return xcSfDetNeg32(xcSfDetKernelCos32(y0, y1));
    return xcSfDetKernelSin32(y0, y1, 1);
    }

// y / x for finite nonzero floats, correctly rounded (rounded mantissa
// quotient, then one rounding where the result is subnormal).
float xcSfDetDiv32(float y, float x)
    {
    u32 by = xcF32Bits(y);
    u32 bx = xcF32Bits(x);
    u32 ay = by & (u32)0x7FFFFFFF;
    u32 ax = bx & (u32)0x7FFFFFFF;
    u32 sign = (by ^ bx) & (u32)0x80000000;
    i32 ey = (i32)(ay >> (u32)23);
    i32 ex = (i32)(ax >> (u32)23);
    if (ey != 0 && ex != 0 && ey - ex >= (i32)-125)
        return y / x;
    u32 my;
    i32 ye;
    if (ey != 0)
        {
        my = (ay & (u32)0x7FFFFF) | (u32)0x800000;
        ye = ey - (i32)127;
        }
    else
        {
        u32 t = ay;
        i32 sh = (i32)0;
        while ((t & (u32)0x800000) == (u32)0)
            {
            t = t << (u32)1;
            sh = sh + (i32)1;
            }
        my = t;
        ye = (i32)-126 - sh;
        }
    u32 mx;
    i32 xe;
    if (ex != 0)
        {
        mx = (ax & (u32)0x7FFFFF) | (u32)0x800000;
        xe = ex - (i32)127;
        }
    else
        {
        u32 t = ax;
        i32 sh = (i32)0;
        while ((t & (u32)0x800000) == (u32)0)
            {
            t = t << (u32)1;
            sh = sh + (i32)1;
            }
        mx = t;
        xe = (i32)-126 - sh;
        }
    float myf = xcF32FromBits((u32)0x3F800000 | (my & (u32)0x7FFFFF));
    float mxf = xcF32FromBits((u32)0x3F800000 | (mx & (u32)0x7FFFFF));
    float q = myf / mxf;                    // in (0.5, 2)
    i32 k = ye - xe;
    i32 eq = (i32)(xcF32Bits(q) >> (u32)23) + k;
    if (eq >= (i32)255)
        return xcF32FromBits(sign | (u32)0x7F800000);
    float r = xcSfDetScaleDown32(q, k);
    return xcF32FromBits(sign | xcF32Bits(r));
    }

// Rounding error of p = a * b (Dekker's product; p is a * b as float),
// without fused multiply-add: 4097 = 2^12 + 1 splits a float into halves.
float xcSfDetTwoProdErr32(float a, float b, float p)
    {
    float ca = 4097.0f * a;
    float ah = ca - (ca - a);
    float al = a - ah;
    float cb = 4097.0f * b;
    float bh = cb - (cb - b);
    float bl = b - bh;
    return ((ah * bh - p) + ah * bl + al * bh) + al * bl;
    }

// atan(x) for float: fdlibm's s_atanf.c, the plain form (under 0.9 ulp).
float xcSfDetAtan32(float x)
    {
    u32 hx = xcF32Bits(x);
    u32 ix = hx & (u32)0x7FFFFFFF;
    if (ix >= (u32)0x50800000)              // |x| >= 2^34
        {
        if (ix > (u32)0x7F800000)
            return xcF32FromBits((u32)0x7FC00000);
        float r = 1.5707962513f + 7.5497894159e-08f;
        if ((hx >> (u32)31) != (u32)0)
            return xcSfDetNeg32(r);
        return r;
        }
    if (ix < (u32)0x31000000)               // |x| < 2^-29: atan(x) = x
        return x;
    i32 id = -1;
    float t = x;
    if (ix >= (u32)0x3EE00000)              // |x| >= 0.4375
        {
        float ax = xcF32FromBits(ix);
        if (ix < (u32)0x3F980000)           // |x| < 1.1875
            {
            if (ix < (u32)0x3F300000)
                {
                id = 0;
                t = (2.0f * ax - 1.0f) / (2.0f + ax);
                }
            else
                {
                id = 1;
                t = (ax - 1.0f) / (ax + 1.0f);
                }
            }
        else
            {
            if (ix < (u32)0x401C0000)
                {
                id = 2;
                t = (ax - 1.5f) / (1.0f + 1.5f * ax);
                }
            else
                {
                id = 3;
                t = -1.0f / ax;
                }
            }
        }
    float z = t * t;
    float w = z * z;
    float s1 = z * (3.3333334327e-01f + w * (1.4285714924e-01f + w * (9.0908870101e-02f + w * (6.6610731184e-02f + w * (4.9768779427e-02f + w * 1.6285819933e-02f)))));
    float s2 = w * (-2.0000000298e-01f + w * (-1.1111110449e-01f + w * (-7.6918758452e-02f + w * (-5.8335702866e-02f + w * (-3.6531571299e-02f)))));
    float S = s1 + s2;
    if (id < 0)
        return x - x * S;
    float hi = 0.0f;
    float lo = 0.0f;
    if (id == 0)
        {
        hi = 4.6364760399e-01f;
        lo = 5.0121582440e-09f;
        }
    else if (id == 1)
        {
        hi = 7.8539812565e-01f;
        lo = 3.7748947079e-08f;
        }
    else if (id == 2)
        {
        hi = 9.8279368877e-01f;
        lo = 3.4473217170e-08f;
        }
    else
        {
        hi = 1.5707962513e+00f;
        lo = 7.5497894159e-08f;
        }
    float r = hi - ((t * S - lo) - t);
    if ((hx >> (u32)31) != (u32)0)
        return xcSfDetNeg32(r);
    return r;
    }

// atan(x) core for atan2: offset + atan(x) + corr rounded once, where corr
// is the quotient residual's contribution dq/(1 + x^2) and offset is
// oh + ol. fdlibm's octant reduction runs with the plain quotient and
// polynomial, and the product t * S and the final sum are carried in two
// floats: under 0.75 ulp.
float xcSfDetAtanCore32(float x, float corrIn, float oh, float ol)
    {
    u32 hx = xcF32Bits(x);
    u32 ix = hx & (u32)0x7FFFFFFF;
    i32 sgn = (hx >> (u32)31) != (u32)0 ? 1 : 0;
    if (ix < (u32)0x31000000)               // |x| < 2^-29
        {
        if (corrIn == 0.0f && oh == 0.0f && ol == 0.0f)
            return x;
        float s = oh + ol;
        float bb = s - oh;
        float e = (oh - (s - bb)) + (ol - bb);
        float t = s + x;
        float b2 = t - s;
        float e2 = (s - (t - b2)) + (x - b2);
        return t + (e + e2 + corrIn);
        }
    if (ix >= (u32)0x50800000)              // |x| >= 2^34
        {
        if (ix > (u32)0x7F800000)
            return xcF32FromBits((u32)0x7FC00000);
        float rhi = 1.5707962513f;
        float r0 = rhi + 7.5497894159e-08f;
        float rbb = r0 - rhi;
        float rl = (rhi - (r0 - rbb)) + (7.5497894159e-08f - rbb);
        if (oh == 0.0f && ol == 0.0f)
            {
            if (sgn != 0)
                return xcSfDetNeg32(r0);
            return r0;
            }
        float s = oh + ol;
        float bb = s - oh;
        float e = (oh - (s - bb)) + (ol - bb);
        float base = sgn != 0 ? xcSfDetNeg32(r0) : r0;
        float basee = sgn != 0 ? xcSfDetNeg32(rl) : rl;
        float t = s + base;
        float b2 = t - s;
        float e2 = (s - (t - b2)) + (base - b2);
        return t + (e + e2 + basee);
        }
    i32 id = -1;
    float t = x;
    if (ix >= (u32)0x3EE00000)              // |x| >= 0.4375
        {
        float ax = xcF32FromBits(ix);
        float num = 0.0f;
        float den = 0.0f;
        if (ix < (u32)0x3F980000)           // |x| < 1.1875
            {
            if (ix < (u32)0x3F300000)
                {
                id = 0;
                num = 2.0f * ax - 1.0f;
                den = 2.0f + ax;
                }
            else
                {
                id = 1;
                num = ax - 1.0f;
                den = ax + 1.0f;
                }
            }
        else
            {
            if (ix < (u32)0x401C0000)
                {
                id = 2;
                num = ax - 1.5f;
                den = 1.5f * ax + 1.0f;
                }
            else
                {
                id = 3;
                num = -1.0f;
                den = ax;
                }
            }
        t = num / den;
        }
    float z = t * t;
    float w = z * z;
    float s1 = z * (3.3333334327e-01f + w * (1.4285714924e-01f + w * (9.0908870101e-02f + w * (6.6610731184e-02f + w * (4.9768779427e-02f + w * 1.6285819933e-02f)))));
    float s2 = w * (-2.0000000298e-01f + w * (-1.1111110449e-01f + w * (-7.6918758452e-02f + w * (-5.8335702866e-02f + w * (-3.6531571299e-02f)))));
    float S = s1 + s2;
    float corr = corrIn;
    if (id >= 0 && sgn != 0)
        corr = xcSfDetNeg32(corr);
    float p = t * S;
    float e = xcSfDetTwoProdErr32(t, S, p);
    float s = t - p;
    float bb = s - t;
    float e2 = (t - (s - bb)) + (-p - bb);
    float smallP = (e2 - e) + corr;
    if (id < 0)
        {
        float s0 = oh + ol;
        float b0 = s0 - oh;
        float e0 = (oh - (s0 - b0)) + (ol - b0);
        float hs = s0 + s;
        float hb = hs - s0;
        float he = (s0 - (hs - hb)) + (s - hb);
        return hs + ((he + e0) + smallP);
        }
    float hi = 0.0f;
    float lo = 0.0f;
    if (id == 0)
        {
        hi = 4.6364760399e-01f;
        lo = 5.0121582440e-09f;
        }
    else if (id == 1)
        {
        hi = 7.8539812565e-01f;
        lo = 3.7748947079e-08f;
        }
    else if (id == 2)
        {
        hi = 9.8279368877e-01f;
        lo = 3.4473217170e-08f;
        }
    else
        {
        hi = 1.5707962513e+00f;
        lo = 7.5497894159e-08f;
        }
    float hneg = sgn != 0 ? xcSfDetNeg32(hi) : hi;
    float c1 = oh + hneg;
    float cb = c1 - oh;
    float c1e = (oh - (c1 - cb)) + (hneg - cb);
    float lneg = sgn != 0 ? xcSfDetNeg32(lo) : lo;
    float clo = ol + lneg + c1e;
    float ps = sgn != 0 ? xcSfDetNeg32(s) : s;
    float hs = c1 + ps;
    float hb = hs - c1;
    float he = (c1 - (hs - hb)) + (ps - hb);
    float sp = sgn != 0 ? xcSfDetNeg32(smallP) : smallP;
    return hs + ((he + clo) + sp);
    }

// The rounding error dq of q = y/x (so y/x = q + dq to about 2^-45), from
// the normalised operands in integer bits: subnormal y or x never enters a
// product or a quotient, and no intermediate can overflow or underflow.
float xcSfDetQuotDq32(float y, float x, float q)
    {
    u32 by = xcF32Bits(y);
    u32 ay = by & (u32)0x7FFFFFFF;
    i32 ey = (i32)(ay >> (u32)23);
    u32 mym = ay & (u32)0x7FFFFF;
    if (ey == 0)
        {
        u32 tt = ay;
        i32 sh = 0;
        while ((tt & (u32)0x800000) == (u32)0)
            {
            tt = tt << (u32)1;
            sh = sh + 1;
            }
        ey = 1 - sh;
        mym = tt & (u32)0x7FFFFF;
        }
    float my = xcF32FromBits(((u32)127 << (u32)23) | mym);
    if ((by >> (u32)31) != (u32)0)
        my = xcSfDetNeg32(my);
    i32 eyu = ey - 127;
    u32 bx = xcF32Bits(x);
    u32 ax = bx & (u32)0x7FFFFFFF;
    i32 ex = (i32)(ax >> (u32)23);
    u32 mxm = ax & (u32)0x7FFFFF;
    if (ex == 0)
        {
        u32 tt = ax;
        i32 sh = 0;
        while ((tt & (u32)0x800000) == (u32)0)
            {
            tt = tt << (u32)1;
            sh = sh + 1;
            }
        ex = 1 - sh;
        mxm = tt & (u32)0x7FFFFF;
        }
    float mx = xcF32FromBits(((u32)127 << (u32)23) | mxm);
    i32 exu = ex - 127;
    i32 d = eyu - exu;
    float mxs = mx;
    if ((bx >> (u32)31) != (u32)0)
        mxs = xcSfDetNeg32(mxs);
    u32 qb = xcF32Bits(q);
    i32 qe = (i32)((qb >> (u32)23) & (u32)0xFF) - d;
    float qn = xcF32FromBits((qb & (u32)0x807FFFFF) | ((u32)qe << (u32)23));
    float np = qn * mxs;
    float ne = xcSfDetTwoProdErr32(qn, mxs, np);
    float ns = my - np;
    float bb = ns - my;
    float ne2 = (my - (ns - bb)) + (-np - bb);
    float rn = (ns + ne2) - ne;
    float tv = rn / mxs;
    if (tv == 0.0f)
        return 0.0f;
    u32 tb = xcF32Bits(tv);
    i32 te = (i32)((tb >> (u32)23) & (u32)0xFF) + d;
    return xcF32FromBits((tb & (u32)0x807FFFFF) | ((u32)te << (u32)23));
    }

// atan2(y, x) for float: e_atan2f.c's edge cases, the ratio carried with
// its rounding error into the atan core, and the pi - z octants as one
// rounding of pi + atan(z).
float xcFdetAtan2(float y, float x)
    {
    i32 hx = (i32)xcF32Bits(x);
    i32 ix = hx & 0x7FFFFFFF;
    i32 hy = (i32)xcF32Bits(y);
    i32 iy = hy & 0x7FFFFFFF;
    if (ix > 0x7F800000 || iy > 0x7F800000)
        return xcF32FromBits((u32)0x7FC00000);
    if (hx == 0x3F800000)                   // x = 1.0: atan(y)
        return xcSfDetAtan32(y);
    i32 m = (i32)((((u32)hy >> (u32)31) & (u32)1) | (((u32)hx >> (u32)30) & (u32)2));
    if (iy == 0)                            // y = +-0
        {
        if (m == 0 || m == 1)
            return y;
        if (m == 2)
            return 3.1415925026e+00f + 1.0000000000e-30f;
        return -(3.1415925026e+00f + 1.0000000000e-30f);
        }
    if (ix == 0)                            // x = +-0
        {
        if (hy < 0)
            return -(1.5707963705e+00f + 1.0000000000e-30f);
        return 1.5707963705e+00f + 1.0000000000e-30f;
        }
    if (ix == 0x7F800000)                   // x infinite
        {
        if (iy == 0x7F800000)
            {
            if (m == 0)
                return 7.8539818525e-01f + 1.0000000000e-30f;
            if (m == 1)
                return -(7.8539818525e-01f + 1.0000000000e-30f);
            if (m == 2)
                return 3.0f * 7.8539818525e-01f + 1.0000000000e-30f;
            return -(3.0f * 7.8539818525e-01f + 1.0000000000e-30f);
            }
        if (m == 0)
            return 0.0f;
        if (m == 1)
            return xcF32FromBits((u32)0x80000000);
        if (m == 2)
            return 3.1415925026e+00f + 1.0000000000e-30f;
        return -(3.1415925026e+00f + 1.0000000000e-30f);
        }
    if (iy == 0x7F800000)                   // y infinite
        {
        if (hy < 0)
            return -(1.5707963705e+00f + 1.0000000000e-30f);
        return 1.5707963705e+00f + 1.0000000000e-30f;
        }
    i32 k = (iy - ix) >> 23;
    if (k > 60)                             // |y/x| > 2^60: +-pi/2
        return hy < 0 ? xcF32FromBits((u32)0xBFC90FDB) : xcF32FromBits((u32)0x3FC90FDB);
    if (hx < 0 && k < -60)                  // 0 > y/x > -2^-60: +-pi
        return hy < 0 ? xcF32FromBits((u32)0xC0490FDB) : xcF32FromBits((u32)0x40490FDB);
    u32 by = xcF32Bits(y);
    u32 bx = xcF32Bits(x);
    i32 ey = (i32)((by >> (u32)23) & (u32)0xFF);
    i32 ex = (i32)((bx >> (u32)23) & (u32)0xFF);
    float q = 0.0f;
    if (ey >= 16 && ex >= 16 && ey - ex >= (i32)-125)
        q = y / x;
    else
        q = xcSfDetDiv32(y, x);
    u32 aq = xcF32Bits(q) & (u32)0x7FFFFFFF;
    if (m == 0 || m == 1)
        {
        if (aq < (u32)0x31000000)           // |y/x| < 2^-29: atan2 = y/x
            return q;
        }
    else
        {
        if (aq < (u32)0x31000000)           // |y/x| < 2^-29: atan2 = +-pi
            return m == 2 ? xcF32FromBits((u32)0x40490FDB) : xcF32FromBits((u32)0xC0490FDB);
        }
    // corr = dq/(1 + q^2), the quotient rounding error's effect on atan(q).
    // For |q| >= 256 it is under 0.004 ulp.
    i32 eq = (i32)(aq >> (u32)23);
    float corr = 0.0f;
    if (eq < 135)
        {
        // The fast residual splits q and x with Dekker's product; keep the
        // quotient's error terms (about y * 2^-24) well above the subnormal
        // range so a device that flushes subnormals gives the same bits.
        if (ey >= 40 && ex >= 16 && ey <= 240 && ex <= 240)
            {
            float p = q * x;
            float pe = xcSfDetTwoProdErr32(q, x, p);
            float s = y - p;
            float bb = s - y;
            float e2 = (y - (s - bb)) + (-p - bb);
            float rem = (s + e2) - pe;
            corr = rem / (x * (1.0f + q * q));
            }
        else
            {
            float dq = xcSfDetQuotDq32(y, x, q);
            corr = dq / (1.0f + q * q);
            }
        }
    if (m == 0 || m == 1)
        return xcSfDetAtanCore32(q, corr, 0.0f, 0.0f);
    float ph = 3.1415925026e+00f;
    float pl = 1.5099578832e-07f;
    if (m == 2)
        return xcSfDetAtanCore32(q, corr, ph, pl);
    float nq = xcSfDetNeg32(q);
    float nc = xcSfDetNeg32(corr);
    return xcSfDetNeg32(xcSfDetAtanCore32(nq, nc, ph, pl));
    }

// __kernel_sin: sine on |x| <= pi/4, y its tail (iy = 0 when y is 0).
double xcSfDetKernelSin64(double x, double y, i32 iy)
    {
    double z = x * x;
    double w = z * z;
    double r = 8.33333333332248946124e-03d + z * (-1.98412698298579493134e-04d + z * 2.75573137070700676789e-06d)
        + z * w * (-2.50507602534068634195e-08d + z * 1.58969099521155010221e-10d);
    double v = z * x;
    if (iy == 0)
        return x + v * (-1.66666666666666324348e-01d + z * r);
    return x - ((z * (0.5d * y - v * r) - y) - v * (-1.66666666666666324348e-01d));
    }

// __kernel_cos: cosine on |x| <= pi/4, y its tail.
double xcSfDetKernelCos64(double x, double y)
    {
    double z = x * x;
    double w = z * z;
    double r = z * (4.16666666666666019037e-02d + z * (-1.38888888888741095749e-03d + z * 2.48015872894767294178e-05d))
        + w * w * (-2.75573143513906633035e-07d + z * (2.08757232129817482790e-09d + z * (-1.13596475577881948265e-11d)));
    double hz = 0.5d * z;
    w = 1.0d - hz;
    return w + (((1.0d - w) - hz) + (z * r - x * y));
    }

// sin(x) (wantCos = 0) or cos(x) (wantCos = 1): s_sin.c / s_cos.c with
// __ieee754_rem_pio2 and __kernel_rem_pio2 (prec = 1), the double
// routines as fdlibm wrote them (they are within 1 ulp already).
// Large-argument sin/cos for double: Payne-Hanek reduction (the kernel of
// FreeBSD's k_rem_pio2.c, prec = 1). Kept out of xcSfDetSinCos64 so the
// common path needs no arrays and a smaller frame.
double xcSfDetSinCosLarge64(double x, i32 wantCos)
    {
    u64 bx = xcSf64Bits(x);
    i32 hx = (i32)(bx >> (u64)32);
    i32 ix = hx & 0x7FFFFFFF;
    double y0 = 0.0d;
    double y1 = 0.0d;
    i32 n = 0;
    i32 e0 = (ix >> 20) - 1046;
    u32 low = (u32)bx;
    u64 zb = ((u64)(u32)(ix - (e0 << 20)) << (u64)32) | (u64)low;
    double z = xcSf64FromBits(zb);
    double tx[3];
    tx[0] = (double)(i32)z;
    z = (z - tx[0]) * 1.67772160000000000000e+07d;      // two24
    tx[1] = (double)(i32)z;
    z = (z - tx[1]) * 1.67772160000000000000e+07d;
    tx[2] = z;
    i32 nx = 3;
    if (tx[2] == 0.0d)
        {
        nx = 2;
        if (tx[1] == 0.0d)
            nx = 1;
        }
    // __kernel_rem_pio2 with prec = 1: jk = jp = 4
    i32 jk = 4;
    i32 jp = 4;
    i32 jx = nx - 1;
    i32 jv = (e0 - 3) / 24;
    if (jv < 0)
        jv = 0;
    i32 q0 = e0 - 24 * (jv + 1);
    double f[20];
    double fq[20];
    double q[20];
    i32 iq[20];
    i32 j = jv - jx;
    i32 m = jx + jk;
    i32 i = 0;
    while (i <= m)
        {
        if (j < 0)
            f[i] = 0.0d;
        else
            f[i] = (double)xcSfDetTwoOverPi64[j];
        i = i + 1;
        j = j + 1;
        }
    i = 0;
    while (i <= jk)
        {
        double fw = 0.0d;
        j = 0;
        while (j <= jx)
            {
            fw = fw + tx[j] * f[jx + i - j];
            j = j + 1;
            }
        q[i] = fw;
        i = i + 1;
        }
    i32 jz = jk;
    i32 more = 1;
    i32 ih = 0;
    while (more != 0)
        {
        more = 0;
        i = 0;
        j = jz;
        double zz = q[jz];
        while (j > 0)
            {
            double fw = (double)(i32)(5.96046447753906250000e-08d * zz);    // twon24
            iq[i] = (i32)(zz - 1.67772160000000000000e+07d * fw);           // two24
            zz = q[j - 1] + fw;
            i = i + 1;
            j = j - 1;
            }
        zz = xcSfDetScalbn64(zz, q0);
        zz = zz - 8.0d * xcSfDetFloor64(zz * 0.125d);
        n = (i32)zz;
        zz = zz - (double)n;
        ih = 0;
        if (q0 > 0)
            {
            i = iq[jz - 1] >> (24 - q0);
            n = n + i;
            iq[jz - 1] = iq[jz - 1] - (i << (24 - q0));
            ih = iq[jz - 1] >> (23 - q0);
            }
        else if (q0 == 0)
            ih = iq[jz - 1] >> 23;
        else if (zz >= 0.5d)
            ih = 2;
        if (ih > 0)
            {
            n = n + 1;
            i32 carry = 0;
            i = 0;
            while (i < jz)
                {
                j = iq[i];
                if (carry == 0)
                    {
                    if (j != 0)
                        {
                        carry = 1;
                        iq[i] = 0x1000000 - j;
                        }
                    }
                else
                    iq[i] = 0xFFFFFF - j;
                i = i + 1;
                }
            if (q0 > 0)
                {
                if (q0 == 1)
                    iq[jz - 1] = iq[jz - 1] & 0x7FFFFF;
                else if (q0 == 2)
                    iq[jz - 1] = iq[jz - 1] & 0x3FFFFF;
                }
            if (ih == 2)
                {
                zz = 1.0d - zz;
                if (carry != 0)
                    zz = zz - xcSfDetScalbn64(1.0d, q0);
                }
            }
        if (zz == 0.0d)
            {
            j = 0;
            i = jz - 1;
            while (i >= jk)
                {
                j = j | iq[i];
                i = i - 1;
                }
            if (j == 0)
                {
                i32 k = 1;
                while (iq[jk - k] == 0)
                    k = k + 1;
                i = jz + 1;
                while (i <= jz + k)
                    {
                    f[jx + i] = (double)xcSfDetTwoOverPi64[jv + i];
                    double fw = 0.0d;
                    j = 0;
                    while (j <= jx)
                        {
                        fw = fw + tx[j] * f[jx + i - j];
                        j = j + 1;
                        }
                    q[i] = fw;
                    i = i + 1;
                    }
                jz = jz + k;
                more = 1;
                }
            }
        if (more == 0)
            {
            if (zz == 0.0d)
                {
                jz = jz - 1;
                q0 = q0 - 24;
                while (iq[jz] == 0)
                    {
                    jz = jz - 1;
                    q0 = q0 - 24;
                    }
                }
            else
                {
                zz = xcSfDetScalbn64(zz, -q0);
                if (zz >= 1.67772160000000000000e+07d)
                    {
                    double fw = (double)(i32)(5.96046447753906250000e-08d * zz);
                    iq[jz] = (i32)(zz - 1.67772160000000000000e+07d * fw);
                    jz = jz + 1;
                    q0 = q0 + 24;
                    iq[jz] = (i32)fw;
                    }
                else
                    iq[jz] = (i32)zz;
                }
            double fw = xcSfDetScalbn64(1.0d, q0);
            i = jz;
            while (i >= 0)
                {
                q[i] = fw * (double)iq[i];
                fw = fw * 5.96046447753906250000e-08d;
                i = i - 1;
                }
            i = jz;
            while (i >= 0)
                {
                fw = 0.0d;
                i32 k = 0;
                while (k <= jp && k <= jz - i)
                    {
                    fw = fw + xcSfDetPio2Word64(k) * q[i + k];
                    k = k + 1;
                    }
                fq[jz - i] = fw;
                i = i - 1;
                }
            // compress fq[] into y0, y1 (prec = 1)
            fw = 0.0d;
            i = jz;
            while (i >= 0)
                {
                fw = fw + fq[i];
                i = i - 1;
                }
            y0 = ih == 0 ? fw : -fw;
            fw = fq[0] - fw;
            i = 1;
            while (i <= jz)
                {
                fw = fw + fq[i];
                i = i + 1;
                }
            y1 = ih == 0 ? fw : -fw;
            }
        }
    n = n & 7;
    if (hx < 0)
        {
        y0 = -y0;
        y1 = -y1;
        n = -n;
        }
    i32 qd = n & 3;
    if (wantCos == 0)
        {
        if (qd == 0)
            return xcSfDetKernelSin64(y0, y1, 1);
        if (qd == 1)
            return xcSfDetKernelCos64(y0, y1);
        if (qd == 2)
            return -xcSfDetKernelSin64(y0, y1, 1);
        return -xcSfDetKernelCos64(y0, y1);
        }
    if (qd == 0)
        return xcSfDetKernelCos64(y0, y1);
    if (qd == 1)
        return -xcSfDetKernelSin64(y0, y1, 1);
    if (qd == 2)
        return -xcSfDetKernelCos64(y0, y1);
    return xcSfDetKernelSin64(y0, y1, 1);
    }

double xcSfDetSinCos64(double x, i32 wantCos)
    {
    u64 bx = xcSf64Bits(x);
    i32 hx = (i32)(bx >> (u64)32);
    i32 ix = hx & 0x7FFFFFFF;
    if (ix <= 0x3FE921FB)                   // |x| ~<= pi/4
        {
        if (wantCos == 0)
            {
            if (ix < 0x3E500000)            // |x| < 2^-26: sin(x) = x
                return x;
            return xcSfDetKernelSin64(x, 0.0d, 0);
            }
        if (ix < 0x3E46A09E)                // |x| < 2^-27 sqrt(2): cos(x) = 1
            return 1.0d;
        return xcSfDetKernelCos64(x, 0.0d);
        }
    if (ix >= 0x7FF00000)                   // inf or NaN
        return xcSf64FromBits((u64)0x7FF8000000000000);
    if (ix >= 0x413921FB)                   // |x| >= 2^20 (pi/2): large
        return xcSfDetSinCosLarge64(x, wantCos);
    double y0 = 0.0d;
    double y1 = 0.0d;
    i32 n = 0;
    double t = x * 6.36619772367581382433e-01d;     // invpio2
    double fn = (double)(i32)(t >= 0.0d ? t + 0.5d : t - 0.5d);
    n = (i32)fn;
    double r = x - fn * 1.57079632673412561417e+00d;        // pio2_1
    double w = fn * 6.07710050650619224932e-11d;            // pio2_1t
    i32 j = ix >> 20;
    y0 = r - w;
    u32 high = (u32)(xcSf64Bits(y0) >> (u64)32);
    i32 i = j - (i32)((high >> 20) & 0x7FF);
    if (i > 16)
        {
        double tt = r;
        w = fn * 6.07710050630396597660e-11d;               // pio2_2
        r = tt - w;
        w = fn * 2.02226624879595063154e-21d - ((tt - r) - w);  // pio2_2t
        y0 = r - w;
        high = (u32)(xcSf64Bits(y0) >> (u64)32);
        i = j - (i32)((high >> 20) & 0x7FF);
        if (i > 49)
            {
            tt = r;
            w = fn * 2.02226624871116645580e-21d;           // pio2_3
            r = tt - w;
            w = fn * 8.47842766036889956997e-32d - ((tt - r) - w);  // pio2_3t
            y0 = r - w;
            }
        }
    y1 = (r - y0) - w;
    i32 qd = n & 3;
    if (wantCos == 0)
        {
        if (qd == 0)
            return xcSfDetKernelSin64(y0, y1, 1);
        if (qd == 1)
            return xcSfDetKernelCos64(y0, y1);
        if (qd == 2)
            return -xcSfDetKernelSin64(y0, y1, 1);
        return -xcSfDetKernelCos64(y0, y1);
        }
    if (qd == 0)
        return xcSfDetKernelCos64(y0, y1);
    if (qd == 1)
        return -xcSfDetKernelSin64(y0, y1, 1);
    if (qd == 2)
        return -xcSfDetKernelCos64(y0, y1);
    return xcSfDetKernelSin64(y0, y1, 1);
    }

// Rounding error of p = a * b (Dekker's product; p is a * b as double),
// without fused multiply-add: 134217729 = 2^27 + 1 splits a double.
double xcSfDetTwoProdErr64(double a, double b, double p)
    {
    double ca = 134217729.0d * a;
    double ah = ca - (ca - a);
    double al = a - ah;
    double cb = 134217729.0d * b;
    double bh = cb - (cb - b);
    double bl = b - bh;
    return ((ah * bh - p) + ah * bl + al * bh) + al * bl;
    }

// atan(x) for double: fdlibm's s_atan.c, the plain form (under 0.8 ulp).
double xcSfDetAtan64(double x)
    {
    u64 bx = xcSf64Bits(x);
    u32 hx = (u32)(bx >> (u64)32);
    u32 lx = (u32)(bx & (u64)0xFFFFFFFF);
    u32 ix = hx & (u32)0x7FFFFFFF;
    if (ix >= (u32)0x44100000)              // |x| >= 2^66
        {
        if (ix > (u32)0x7FF00000 || (ix == (u32)0x7FF00000 && lx != (u32)0))
            return xcSf64FromBits((u64)0x7FF8000000000000);
        double r = 1.57079632679489655800e+00d + 6.12323399573676603587e-17d;
        if ((hx >> (u32)31) != (u32)0)
            return -r;
        return r;
        }
    if (ix < (u32)0x3E400000)               // |x| < 2^-27: atan(x) = x
        return x;
    i32 id = -1;
    double t = x;
    if (ix >= (u32)0x3FDC0000)              // |x| >= 0.4375
        {
        double ax = xcSf64FromBits(((u64)ix << (u64)32) | (u64)lx);
        if (ix < (u32)0x3FF30000)           // |x| < 1.1875
            {
            if (ix < (u32)0x3FE60000)
                {
                id = 0;
                t = (2.0d * ax - 1.0d) / (2.0d + ax);
                }
            else
                {
                id = 1;
                t = (ax - 1.0d) / (ax + 1.0d);
                }
            }
        else
            {
            if (ix < (u32)0x40038000)
                {
                id = 2;
                t = (ax - 1.5d) / (1.0d + 1.5d * ax);
                }
            else
                {
                id = 3;
                t = -1.0d / ax;
                }
            }
        }
    double z = t * t;
    double w = z * z;
    double s1 = z * (3.33333333333329318027e-01d + w * (1.42857142725034663711e-01d + w * (9.09088713343650656196e-02d + w * (6.66107313738753120669e-02d + w * (4.97687799461593236017e-02d + w * 1.62858201153657823623e-02d)))));
    double s2 = w * (-1.99999999998764832476e-01d + w * (-1.11111104054623557880e-01d + w * (-7.69187620504482999495e-02d + w * (-5.83357013379057348645e-02d + w * (-3.65315727442169155270e-02d)))));
    double S = s1 + s2;
    if (id < 0)
        return x - x * S;
    double hi = 0.0d;
    double lo = 0.0d;
    if (id == 0)
        {
        hi = 4.63647609000806093515e-01d;
        lo = 2.26987774529616870924e-17d;
        }
    else if (id == 1)
        {
        hi = 7.85398163397448278999e-01d;
        lo = 3.06161699786838301793e-17d;
        }
    else if (id == 2)
        {
        hi = 9.82793723247329054082e-01d;
        lo = 1.39033110312309984516e-17d;
        }
    else
        {
        hi = 1.57079632679489655800e+00d;
        lo = 6.12323399573676603587e-17d;
        }
    double r = hi - ((t * S - lo) - t);
    if ((hx >> (u32)31) != (u32)0)
        return -r;
    return r;
    }

// atan(x) core for atan2: offset + atan(x) + corr rounded once, where corr
// is the quotient residual's contribution dq/(1 + x^2) and offset is
// oh + ol; the product t * S and the final sum are carried in two doubles:
// under 0.75 ulp.
double xcSfDetAtanCore64(double x, double corrIn, double oh, double ol)
    {
    u64 bx = xcSf64Bits(x);
    u32 hx = (u32)(bx >> (u64)32);
    u32 lx = (u32)(bx & (u64)0xFFFFFFFF);
    u32 ix = hx & (u32)0x7FFFFFFF;
    i32 sgnneg = (hx >> (u32)31) != (u32)0 ? 1 : 0;
    if (ix < (u32)0x3E400000)               // |x| < 2^-27
        {
        if (corrIn == 0.0d && oh == 0.0d && ol == 0.0d)
            return x;
        double s0 = oh + ol;
        double bb = s0 - oh;
        double e0 = (oh - (s0 - bb)) + (ol - bb);
        double hs = s0 + x;
        double hb = hs - s0;
        double he = (s0 - (hs - hb)) + (x - hb);
        return hs + (e0 + he + corrIn);
        }
    if (ix >= (u32)0x44100000)              // |x| >= 2^66
        {
        if (ix > (u32)0x7FF00000 || (ix == (u32)0x7FF00000 && lx != (u32)0))
            return xcSf64FromBits((u64)0x7FF8000000000000);
        double rhi = 1.57079632679489655800e+00d;
        double r0 = rhi + 6.12323399573676603587e-17d;
        double rbb = r0 - rhi;
        double rl = (rhi - (r0 - rbb)) + (6.12323399573676603587e-17d - rbb);
        if (oh == 0.0d && ol == 0.0d)
            {
            if (sgnneg != 0)
                return -r0;
            return r0;
            }
        double s0 = oh + ol;
        double b0 = s0 - oh;
        double e0 = (oh - (s0 - b0)) + (ol - b0);
        double base = sgnneg != 0 ? -r0 : r0;
        double basee = sgnneg != 0 ? -rl : rl;
        double hs = s0 + base;
        double hb = hs - s0;
        double he = (s0 - (hs - hb)) + (base - hb);
        return hs + (e0 + he + basee);
        }
    i32 id = -1;
    double t = x;
    if (ix >= (u32)0x3FDC0000)              // |x| >= 0.4375
        {
        double ax = xcSf64FromBits(((u64)ix << (u64)32) | (u64)lx);
        double num = 0.0d;
        double den = 0.0d;
        if (ix < (u32)0x3FF30000)           // |x| < 1.1875
            {
            if (ix < (u32)0x3FE60000)
                {
                id = 0;
                num = 2.0d * ax - 1.0d;
                den = 2.0d + ax;
                }
            else
                {
                id = 1;
                num = ax - 1.0d;
                den = ax + 1.0d;
                }
            }
        else
            {
            if (ix < (u32)0x40038000)
                {
                id = 2;
                num = ax - 1.5d;
                den = 1.5d * ax + 1.0d;
                }
            else
                {
                id = 3;
                num = -1.0d;
                den = ax;
                }
            }
        t = num / den;
        }
    double z = t * t;
    double w = z * z;
    double s1 = z * (3.33333333333329318027e-01d + w * (1.42857142725034663711e-01d + w * (9.09088713343650656196e-02d + w * (6.66107313738753120669e-02d + w * (4.97687799461593236017e-02d + w * 1.62858201153657823623e-02d)))));
    double s2 = w * (-1.99999999998764832476e-01d + w * (-1.11111104054623557880e-01d + w * (-7.69187620504482999495e-02d + w * (-5.83357013379057348645e-02d + w * (-3.65315727442169155270e-02d)))));
    double S = s1 + s2;
    double corr = corrIn;
    if (id >= 0 && sgnneg != 0)
        corr = -corr;
    double p = t * S;
    double e = xcSfDetTwoProdErr64(t, S, p);
    double s = t - p;
    double bb = s - t;
    double e2 = (t - (s - bb)) + (-p - bb);
    double smallP = (e2 - e) + corr;
    if (id < 0)
        {
        double s0 = oh + ol;
        double b0 = s0 - oh;
        double e0 = (oh - (s0 - b0)) + (ol - b0);
        double hs = s0 + s;
        double hb = hs - s0;
        double he = (s0 - (hs - hb)) + (s - hb);
        return hs + ((he + e0) + smallP);
        }
    double hi = 0.0d;
    double lo = 0.0d;
    if (id == 0)
        {
        hi = 4.63647609000806093515e-01d;
        lo = 2.26987774529616870924e-17d;
        }
    else if (id == 1)
        {
        hi = 7.85398163397448278999e-01d;
        lo = 3.06161699786838301793e-17d;
        }
    else if (id == 2)
        {
        hi = 9.82793723247329054082e-01d;
        lo = 1.39033110312309984516e-17d;
        }
    else
        {
        hi = 1.57079632679489655800e+00d;
        lo = 6.12323399573676603587e-17d;
        }
    double hneg = sgnneg != 0 ? -hi : hi;
    double c1 = oh + hneg;
    double cb = c1 - oh;
    double c1e = (oh - (c1 - cb)) + (hneg - cb);
    double lneg = sgnneg != 0 ? -lo : lo;
    double clo = ol + lneg + c1e;
    double ps = sgnneg != 0 ? -s : s;
    double hs = c1 + ps;
    double hb = hs - c1;
    double he = (c1 - (hs - hb)) + (ps - hb);
    double sp = sgnneg != 0 ? -smallP : smallP;
    return hs + ((he + clo) + sp);
    }

// The rounding error dq of q = y/x (so y/x = q + dq to about 2^-105), from
// the normalised operands in integer bits: subnormal y or x never enters a
// product or a quotient, and no intermediate can overflow or underflow.
double xcSfDetQuotDq64(double y, double x, double q)
    {
    u64 by = xcSf64Bits(y);
    u32 hy = (u32)(by >> (u64)32);
    u32 ly = (u32)(by & (u64)0xFFFFFFFF);
    u32 ay = (u32)((by >> (u64)32) & (u64)0x7FFFFFFF);
    u64 mym = ((u64)ay << (u64)32 | (u64)ly) & (u64)0x000FFFFFFFFFFFFF;
    i32 ey = (i32)(ay >> (u32)20);
    if (ey == 0)
        {
        u64 tt = ((u64)ay << (u64)32) | (u64)ly;
        i32 sh = 0;
        while ((tt & (u64)0x0010000000000000) == (u64)0)
            {
            tt = tt << (u64)1;
            sh = sh + 1;
            }
        ey = 1 - sh;
        mym = tt & (u64)0x000FFFFFFFFFFFFF;
        }
    double my = xcSf64FromBits(((u64)127 << (u64)52) | mym);
    if ((hy >> (u32)31) != (u32)0)
        my = -my;
    i32 eyu = ey - 127;
    u64 bx = xcSf64Bits(x);
    u32 hx = (u32)(bx >> (u64)32);
    u32 lx = (u32)(bx & (u64)0xFFFFFFFF);
    u32 ax = (u32)((bx >> (u64)32) & (u64)0x7FFFFFFF);
    u64 mxm = ((u64)ax << (u64)32 | (u64)lx) & (u64)0x000FFFFFFFFFFFFF;
    i32 ex = (i32)(ax >> (u32)20);
    if (ex == 0)
        {
        u64 tt = ((u64)ax << (u64)32) | (u64)lx;
        i32 sh = 0;
        while ((tt & (u64)0x0010000000000000) == (u64)0)
            {
            tt = tt << (u64)1;
            sh = sh + 1;
            }
        ex = 1 - sh;
        mxm = tt & (u64)0x000FFFFFFFFFFFFF;
        }
    double mx = xcSf64FromBits(((u64)127 << (u64)52) | mxm);
    i32 exu = ex - 127;
    i32 d = eyu - exu;
    double mxs = mx;
    if ((hx >> (u32)31) != (u32)0)
        mxs = -mxs;
    u64 qb = xcSf64Bits(q);
    i64 qe = (i64)((qb >> (u64)52) & (u64)0x7FF) - (i64)d;
    double qn = xcSf64FromBits((qb & (u64)0x800FFFFFFFFFFFFF) | ((u64)qe << (u64)52));
    double np = qn * mxs;
    double ne = xcSfDetTwoProdErr64(qn, mxs, np);
    double ns = my - np;
    double bb = ns - my;
    double ne2 = (my - (ns - bb)) + (-np - bb);
    double rn = (ns + ne2) - ne;
    double tv = rn / mxs;
    if (tv == 0.0d)
        return 0.0d;
    u64 tb = xcSf64Bits(tv);
    i64 te = (i64)((tb >> (u64)52) & (u64)0x7FF) + (i64)d;
    return xcSf64FromBits((tb & (u64)0x800FFFFFFFFFFFFF) | ((u64)te << (u64)52));
    }

// atan2(y, x) for double: e_atan2.c's edge cases, the ratio carried with
// its rounding error into the atan core, and the pi - z octants as one
// rounding of pi + atan(z).
double xcFdetAtan264(double y, double x)
    {
    u64 xb = xcSf64Bits(x);
    u64 yb = xcSf64Bits(y);
    u32 hx = (u32)(xb >> (u64)32);
    u32 lx = (u32)(xb & (u64)0xFFFFFFFF);
    u32 hy = (u32)(yb >> (u64)32);
    u32 ly = (u32)(yb & (u64)0xFFFFFFFF);
    u32 ix = hx & (u32)0x7FFFFFFF;
    u32 iy = hy & (u32)0x7FFFFFFF;
    if (ix > (u32)0x7FF00000 || (ix == (u32)0x7FF00000 && lx != (u32)0) || iy > (u32)0x7FF00000 || (iy == (u32)0x7FF00000 && ly != (u32)0))
        return xcSf64FromBits((u64)0x7FF8000000000000);
    if (hx == (u32)0x3FF00000 && lx == (u32)0)
        return xcSfDetAtan64(y);
    i32 m = (i32)((((u32)hy >> (u32)31) & (u32)1) | (((u32)hx >> (u32)30) & (u32)2));
    if ((iy | ly) == (u32)0)                // y = +-0
        {
        if (m == 0 || m == 1)
            return y;
        double r = 3.1415926535897931160d + 1.0e-300d;
        if (m == 2)
            return r;
        return -r;
        }
    if ((ix | lx) == (u32)0)                // x = +-0
        {
        double r = 1.5707963267948965580d + 1.0e-300d;
        if (hy >= (u32)0x80000000)
            return -r;
        return r;
        }
    if (ix == (u32)0x7FF00000)              // x infinite
        {
        if (iy == (u32)0x7FF00000)
            {
            double q4 = 7.8539816339744827900e-01d + 1.0e-300d;
            if (m == 0)
                return q4;
            if (m == 1)
                return -q4;
            if (m == 2)
                return 3.0d * q4;
            return -3.0d * q4;
            }
        if (m == 0)
            return 0.0d;
        if (m == 1)
            return xcSf64FromBits((u64)0x8000000000000000);
        double r = 3.1415926535897931160d + 1.0e-300d;
        if (m == 2)
            return r;
        return -r;
        }
    if (iy == (u32)0x7FF00000)              // y infinite
        {
        double r = 1.5707963267948965580d + 1.0e-300d;
        if (hy >= (u32)0x80000000)
            return -r;
        return r;
        }
    i32 k = ((i32)(iy - ix)) >> 20;
    double PI_HI = 3.1415926535897931160d;
    double PI_LO = 1.2246467991473531772e-16d;
    if (k > 60)
        {
        if (hy >= (u32)0x80000000)
            return -1.5707963267948965580d;
        return 1.5707963267948965580d;
        }
    if (hx >= (u32)0x80000000 && k < -60)
        {
        if (hy >= (u32)0x80000000)
            return -PI_HI;
        return PI_HI;
        }
    double q = y / x;
    u32 qh = (u32)(xcSf64Bits(q) >> (u64)32) & (u32)0x7FFFFFFF;
    if (m == 0 || m == 1)
        {
        if (qh < (u32)0x3E400000)           // |y/x| < 2^-27: atan2 = y/x
            return q;
        }
    else
        {
        if (qh < (u32)0x3C900000)           // |y/x| < 2^-53: atan2 = +-pi
            {
            double h0 = PI_HI + PI_LO;
            double hb = h0 - PI_HI;
            double l0 = (PI_HI - (h0 - hb)) + (PI_LO - hb);
            double r = h0 + l0;
            if (m == 2)
                return r;
            return -r;
            }
        }
    // corr = dq/(1 + q^2), the quotient rounding error's effect on atan(q).
    // For |q| >= 1024 it is under 0.0005 ulp.
    i32 ey = (i32)(((u32)(yb >> (u64)52)) & (u32)0x7FF);
    i32 ex = (i32)(((u32)(xb >> (u64)52)) & (u32)0x7FF);
    i32 eq = (i32)(qh >> (u32)20);
    double corr = 0.0d;
    if (eq < 1033)
        {
        if (ey >= 100 && ex >= 100 && ey <= 2030 && ex <= 2030)
            {
            double p = q * x;
            double pe = xcSfDetTwoProdErr64(q, x, p);
            double s = y - p;
            double bb = s - y;
            double e2 = (y - (s - bb)) + (-p - bb);
            double rem = (s + e2) - pe;
            corr = rem / (x * (1.0d + q * q));
            }
        else
            {
            double dq = xcSfDetQuotDq64(y, x, q);
            corr = dq / (1.0d + q * q);
            }
        }
    if (m == 0 || m == 1)
        return xcSfDetAtanCore64(q, corr, 0.0d, 0.0d);
    if (m == 2)
        return xcSfDetAtanCore64(q, corr, PI_HI, PI_LO);
    return -xcSfDetAtanCore64(-q, -corr, PI_HI, PI_LO);
    }

// ── the public sin, cos, atan and atan2 routines ─────────────────────────

float xcFdetSin(float x)
    {
    return xcSfDetSinCos32(x, 0);
    }

float xcFdetCos(float x)
    {
    return xcSfDetSinCos32(x, 1);
    }

float xcFdetAtan(float x)
    {
    return xcSfDetAtan32(x);
    }

double xcFdetSin64(double x)
    {
    return xcSfDetSinCos64(x, 0);
    }

double xcFdetCos64(double x)
    {
    return xcSfDetSinCos64(x, 1);
    }

double xcFdetAtan64(double x)
    {
    return xcSfDetAtan64(x);
    }
