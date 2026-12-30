// MathDet.xc — deterministic exp, ln, pow and tanh for float and double.
//
// The routines the Math class calls for exp, ln, pow and tanh on the CPU, and
// which a GPU kernel prints as helper functions (the par emitters recognise
// the names xcFdet*): the same IEEE operations in the same order on every
// machine, so a result computed on one CPU target or GPU matches the bits of
// one computed on another.
//
// No tables, no FMA, no library calls: only IEEE add, subtract, multiply,
// divide (correctly rounded on every CPU and, under :goal(accuracy), on every
// GPU), compare, conversions between float and integer, and integer bit
// operations. The float routines use only float and 32-bit integer
// arithmetic, so a GPU without double or 64-bit integers runs them as they
// are. No float operation in them has a subnormal operand or result: a
// subnormal input is normalised in integer bits, a subnormal result is
// rounded from the bits (xcSfDetScaleDown32), and every intermediate stays in
// float's normal range or is too small to change the sum it joins. A GPU that
// flushes subnormal floats to zero therefore returns the same bits. The double
// routines run on the CPUs and on CUDA, which keep subnormal doubles.
//
// The algorithms are FreeBSD msun's (from Sun's fdlibm): e_expf.c / e_exp.c,
// e_logf.c / e_log.c, e_powf.c / e_pow.c and s_expm1f.c / s_expm1.c, ported
// operation for operation. The changes:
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
//     (Coefficients by the Remez algorithm against tanh in high precision.)
//
// Accuracy, measured against a high-precision reference (tests/ulp):
// exhaustively over all 2^32 float inputs for exp, ln and tanh; by large
// samples and boundary sweeps for pow and the double functions. exp, ln and
// tanh are within 1 ulp, pow within 2 ulp (see the Math page for the measured
// figures). Edge values follow IEEE 754 / C Annex F.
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
