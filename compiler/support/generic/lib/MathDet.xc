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
// GPU), compare and integer bit operations. float values are carried in
// float-float pairs (hi + lo, exact error-free transforms: two-sum and
// Dekker's split for the product); double values in double-double pairs. Every
// arithmetic step is on normal numbers: subnormal inputs are normalised in
// integer bits and subnormal outputs are rounded from the bits (xcSfDetRound32,
// xcSfDetRound64), so a GPU's flush of subnormal floats changes nothing.
//
// Accuracy: exp, ln and tanh are within 1 ulp of the exact result, and pow
// within 2 ulp (in practice the extended precision leaves under 2^-40 relative
// error in float and under 2^-70 in double, so the rounded result is within an
// ulp everywhere). Edge values follow IEEE 754 / C Annex F; see the Math page.
//
// The polynomials (minimax, descending powers; each coefficient as a hi/lo
// pair):
//   exp(r) = 1 + r + r^2 P(r),  |r| <= ln2/2:
//     float:  degree 8 in r, error < 8e-15 on [-0.35, 0.35]
//     double: degree 13 in r, error < 2.5e-24
//   ln(m) = 2s W(s^2),  s = (m - 1)/(m + 1),  m in [sqrt(2)/2, sqrt(2)):
//     float:  degree 6 in s^2, error < 2e-16 on [0, 0.02947]
//     double: degree 9 in s^2, error < 5.3e-23
//   tanh(x): odd; x for |x| < 2^-26 (float) / 2^-54 (double); x - x^3/3 for
//     |x| < 2^-12 (float) / 2^-20 (double); sign(x)*(1 - t)/(1 + t) with
//     t = exp(-2|x|) carried in the extended precision otherwise; +-1 above
//     1 + 1 ulp (9.02 float, 19.1 double).
//   pow(x, y) = exp(y ln|x|) with ln|x| and the product in extended precision.
//
// This file is part of the xcc runtime library (GPL v3 with the runtime
// exception; see Math.xc).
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

// Whether a finite float is an integer and its parity: 0 not an integer,
// 1 even integer, 2 odd integer.
i32 xcSfDetF32Parity(float y)
    {
    u32 b = xcF32Bits(y) & (u32)0x7FFFFFFF;
    u32 e = b >> (u32)23;
    if (e == (u32)0)
        return b == (u32)0 ? (i32)1 : (i32)0;
    if (e < (u32)127)
        return (i32)0;
    if (e > (u32)150)
        return (i32)1;
    u32 sh = (u32)150 - e;
    u32 sig = (u32)0x800000 | (b & (u32)0x7FFFFF);
    if (sh > (u32)0 && (sig & (((u32)1 << sh) - (u32)1)) != (u32)0)
        return (i32)0;
    return (((sig >> sh) & (u32)1) != (u32)0) ? (i32)2 : (i32)1;
    }

i32 xcSfDetF64Parity(double y)
    {
    u64 b = xcSf64Bits(y) & (u64)0x7FFFFFFFFFFFFFFF;
    u64 e = b >> (u64)52;
    if (e == (u64)0)
        return b == (u64)0 ? (i32)1 : (i32)0;
    if (e < (u64)1023)
        return (i32)0;
    if (e > (u64)1075)
        return (i32)1;
    u32 sh = (u32)1075 - (u32)e;
    u64 sig = (u64)0x10000000000000 | (b & (u64)0xFFFFFFFFFFFFF);
    if (sh > (u32)0 && (sig & (((u64)1 << sh) - (u64)1)) != (u64)0)
        return (i32)0;
    return (((sig >> sh) & (u64)1) != (u64)0) ? (i32)2 : (i32)1;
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
        // error message a GPU helper cannot reach.
        u32 nb = (u32)(172 - k);
        u64 m = (u64)mant;
        u64 q = (u64)0;
        u64 rem = (u64)0;
        i32 bi = (i32)nb;
        while (bi >= (i32)0)
            {
            rem = rem << (u64)1;
            if (bi == (i32)nb)
                rem = rem | (u64)1;
            if (rem >= m)
                {
                rem = rem - m;
                q = q | ((u64)1 << (u32)bi);
                }
            bi = bi - (i32)1;
            }
        u64 two = rem << (u64)1;
        if (two > m || (two == m && (q & (u64)1) != (u64)0))
            q = q + (u64)1;
        return xcF32FromBits(sign | (u32)q);
        }
    float q = 1.0 / (float)mant;
    u32 qb = xcF32Bits(q);
    i32 expo = (i32)(qb >> (u32)23) + (i32)23 - k;
    if (expo >= (i32)255)
        return xcF32FromBits(sign | (u32)0x7F800000);
    return xcF32FromBits(sign | ((u32)expo << (u32)23) | (qb & (u32)0x7FFFFF));
    }

// (hi + lo) * 2^k rounded to the nearest float, ties to even, with overflow
// and subnormal results built from the bits. hi is a normal float or zero
// (a subnormal hi is normalised in integer bits); lo is normal or zero,
// |lo| <= half an ulp of hi. No arithmetic touches a subnormal value: a GPU
// that flushes subnormals gives the same bits as the CPU.
float xcSfDetRound32(float hi, float lo, i32 k)
    {
    u32 hb = xcF32Bits(hi);
    u32 sign = hb & (u32)0x80000000;
    u32 ab = hb & (u32)0x7FFFFFFF;
    if (ab == (u32)0)
        return hi;
    float h = 0.0;
    float l = lo;
    i32 kk = k;
    u32 mant;
    i32 e;
    u32 eb = ab >> (u32)23;
    if (eb != (u32)0)
        {
        mant = (ab & (u32)0x7FFFFF) | (u32)0x800000;
        e = (i32)eb;
        h = xcF32FromBits(ab);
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
        e = (i32)1 - sh;
        h = xcF32FromBits(((u32)127 << (u32)23) | (t & (u32)0x7FFFFF));
        l = 0.0;
        kk = kk + e - (i32)127;
        e = (i32)127;
        }
    if ((hb & (u32)0x80000000) != (u32)0)
        {
        h = -h;
        l = -l;
        }
    if (e < (i32)23)
        {
        h = h * 18446744073709551616.0;
        l = l * 18446744073709551616.0;
        kk = kk - (i32)64;
        e = e + (i32)64;
        }
    u32 ab2 = xcF32Bits(h);
    mant = (ab2 & (u32)0x7FFFFF) | (u32)0x800000;
    float factor = xcF32FromBits((u32)(150 - e + 127) << (u32)23);
    float delta = l * factor;
    i32 E = e + kk - (i32)150;
    if (E >= (i32)-149)
        {
        float r = (float)mant + delta;
        u32 n = (u32)r;
        if (n == (u32)0x1000000)
            {
            n = (u32)0x800000;
            E = E + (i32)1;
            }
        i32 biased = E + (i32)150;
        if (biased >= (i32)255)
            return xcF32FromBits(sign | (u32)0x7F800000);
        return xcF32FromBits(sign | ((u32)biased << (u32)23) | (n & (u32)0x7FFFFF));
        }
    i32 S = (i32)-149 - E;
    if (S >= (i32)25)
        return xcF32FromBits(sign);
    u32 base = mant >> (u32)S;
    u32 rem = mant & (((u32)1 << (u32)S) - (u32)1);
    u32 half = (u32)1 << (u32)(S - (i32)1);
    i32 diff = (i32)rem - (i32)half;
    bool up;
    if (diff > (i32)0)
        up = true;
    else if (diff < (i32)0)
        up = false;
    else if (delta > 0.0)
        up = true;
    else if (delta < 0.0)
        up = false;
    else
        up = (base & (u32)1) != (u32)0;
    if (up)
        base = base + (u32)1;
    return xcF32FromBits(sign | base);
    }

// The same for a double (hi normal or zero, lo normal or zero).
double xcSfDetRound64(double hi, double lo, i32 k)
    {
    u64 hb = xcSf64Bits(hi);
    u64 sign = hb & (u64)0x8000000000000000;
    u64 ab = hb & (u64)0x7FFFFFFFFFFFFFFF;
    if (ab == (u64)0)
        return hi;
    double h = 0.0d;
    double l = lo;
    i32 kk = k;
    u64 mant;
    i32 e;
    u64 eb = ab >> (u64)52;
    if (eb != (u64)0)
        {
        mant = (ab & (u64)0xFFFFFFFFFFFFF) | (u64)0x10000000000000;
        e = (i32)eb;
        h = xcSf64FromBits(ab);
        }
    else
        {
        u64 t = ab;
        i32 sh = (i32)0;
        while ((t & (u64)0x10000000000000) == (u64)0)
            {
            t = t << (u64)1;
            sh = sh + (i32)1;
            }
        mant = t;
        e = (i32)1 - sh;
        h = xcSf64FromBits(((u64)1023 << (u64)52) | (t & (u64)0xFFFFFFFFFFFFF));
        l = 0.0d;
        kk = kk + e - (i32)1023;
        e = (i32)1023;
        }
    if ((hb & (u64)0x8000000000000000) != (u64)0)
        {
        h = -h;
        l = -l;
        }
    if (e < (i32)52)
        {
        h = h * 1.3407807929942597e+154d;
        l = l * 1.3407807929942597e+154d;
        kk = kk - (i32)512;
        e = e + (i32)512;
        }
    u64 ab2 = xcSf64Bits(h);
    mant = (ab2 & (u64)0xFFFFFFFFFFFFF) | (u64)0x10000000000000;
    double factor = xcSf64FromBits((u64)(1075 - e + 1023) << (u64)52);
    double delta = l * factor;
    i32 E = e + kk - (i32)1075;
    if (E >= (i32)-1074)
        {
        double r = (double)mant + delta;
        u64 n = (u64)r;
        if (n == (u64)0x20000000000000)
            {
            n = (u64)0x10000000000000;
            E = E + (i32)1;
            }
        i32 biased = E + (i32)1075;
        if (biased >= (i32)2047)
            return xcSf64FromBits(sign | (u64)0x7FF0000000000000);
        return xcSf64FromBits(sign | ((u64)biased << (u64)52) | (n & (u64)0xFFFFFFFFFFFFF));
        }
    i32 S = (i32)-1074 - E;
    if (S >= (i32)54)
        return xcSf64FromBits(sign);
    u64 base = mant >> (u64)S;
    u64 rem = mant & (((u64)1 << (u64)S) - (u64)1);
    u64 half = (u64)1 << (u64)(S - (i32)1);
    i64 diff = (i64)rem - (i64)half;
    bool up;
    if (diff > (i64)0)
        up = true;
    else if (diff < (i64)0)
        up = false;
    else if (delta > 0.0d)
        up = true;
    else if (delta < 0.0d)
        up = false;
    else
        up = (base & (u64)1) != (u64)0;
    if (up)
        base = base + (u64)1;
    return xcSf64FromBits(sign | base);
    }

float xcFdetExpX(float xh, float xl)
    {
    u32 hb = xcF32Bits(xh);
    if ((hb & (u32)0x7FFFFFFF) > (u32)0x7F800000) return xcF32FromBits((u32)0x7FC00000);
    if (xh > 110.0) return xcF32FromBits((u32)0x7F800000);
    if (xh < -110.0) return 0.0;
    if (xh < 1.4901161193847656e-08 && xh > -1.4901161193847656e-08 && xl < 1.4901161193847656e-08 && xl > -1.4901161193847656e-08) return 1.0;
    float t1 = xh * 1.4426950216293335;
    float kf2 = (t1 + 12582912.0) - 12582912.0;
    i32 k3 = (i32)kf2;
    float p4 = kf2 * 0.693145751953125;
    float c8 = 4097.0 * kf2;
    float hi9 = c8 - (c8 - kf2);
    float lo10 = kf2 - hi9;
    float p5 = kf2 * 1.428606765330187e-06;
    float e6 = ((hi9 * 1.428606765797138e-06 - p5) + hi9 * -4.669508405562953e-13 + lo10 * 1.428606765797138e-06) + lo10 * -4.669508405562953e-13;
    float p7 = kf2 * 5.497923148104107e-14;
    float s11 = p4 + p5;
    float b12 = s11 - p4;
    float e13 = (p4 - (s11 - b12)) + (p5 - b12);
    e13 = e13 + e6;
    float kh14 = s11 + e13;
    float b16 = kh14 - s11;
    float kl15 = (s11 - (kh14 - b16)) + (e13 - b16);
    float s17 = kh14 + p7;
    float b19 = s17 - kh14;
    float e18 = (kh14 - (s17 - b19)) + (p7 - b19);
    e18 = e18 + (kl15 + 0.0);
    float h20 = s17 + e18;
    float b22 = h20 - s17;
    float l21 = (s17 - (h20 - b22)) + (e18 - b22);
    float nh23 = -h20;
    float nl24 = -l21;
    float s25 = xh + nh23;
    float b27 = s25 - xh;
    float e26 = (xh - (s25 - b27)) + (nh23 - b27);
    e26 = e26 + (xl + nl24);
    float h28 = s25 + e26;
    float b30 = h28 - s25;
    float l29 = (s25 - (h28 - b30)) + (e26 - b30);
    float c31 = 4097.0 * h28;
    float hi32 = c31 - (c31 - h28);
    float lo33 = h28 - hi32;
    float c34 = 4097.0 * 2.7614919417828787e-07;
    float hi35 = c34 - (c34 - 2.7614919417828787e-07);
    float lo36 = 2.7614919417828787e-07 - hi35;
    float p37 = 2.7614919417828787e-07 * h28;
    float e38 = ((hi35 * hi32 - p37) + hi35 * lo33 + lo36 * hi32) + lo36 * lo33;
    e38 = e38 + (-5.000544977959908e-15 * h28 + 2.7614919417828787e-07 * l29);
    float h39 = p37 + e38;
    float b41 = h39 - p37;
    float l40 = (p37 - (h39 - b41)) + (e38 - b41);
    float s42 = h39 + 2.7626449536910513e-06;
    float b44 = s42 - h39;
    float e43 = (h39 - (s42 - b44)) + (2.7626449536910513e-06 - b44);
    e43 = e43 + (l40 + 9.535919959485079e-14);
    float h45 = s42 + e43;
    float b47 = h45 - s42;
    float l46 = (s42 - (h45 - b47)) + (e43 - b47);
    float c48 = 4097.0 * h45;
    float hi49 = c48 - (c48 - h45);
    float lo50 = h45 - hi49;
    float p51 = h45 * h28;
    float e52 = ((hi49 * hi32 - p51) + hi49 * lo33 + lo50 * hi32) + lo50 * lo33;
    e52 = e52 + (l46 * h28 + h45 * l29);
    float h53 = p51 + e52;
    float b55 = h53 - p51;
    float l54 = (p51 - (h53 - b55)) + (e52 - b55);
    float s56 = h53 + 2.48015348915942e-05;
    float b58 = s56 - h53;
    float e57 = (h53 - (s56 - b58)) + (2.48015348915942e-05 - b58);
    e57 = e57 + (l54 + -5.265445740011698e-13);
    float h59 = s56 + e57;
    float b61 = h59 - s56;
    float l60 = (s56 - (h59 - b61)) + (e57 - b61);
    float c62 = 4097.0 * h59;
    float hi63 = c62 - (c62 - h59);
    float lo64 = h59 - hi63;
    float p65 = h59 * h28;
    float e66 = ((hi63 * hi32 - p65) + hi63 * lo33 + lo64 * hi32) + lo64 * lo33;
    e66 = e66 + (l60 * h28 + h59 * l29);
    float h67 = p65 + e66;
    float b69 = h67 - p65;
    float l68 = (p65 - (h67 - b69)) + (e66 - b69);
    float s70 = h67 + 0.00019841206085402519;
    float b72 = s70 - h67;
    float e71 = (h67 - (s70 - b72)) + (0.00019841206085402519 - b72);
    e71 = e71 + (l68 + 2.1796640013727053e-12);
    float h73 = s70 + e71;
    float b75 = h73 - s70;
    float l74 = (s70 - (h73 - b75)) + (e71 - b75);
    float c76 = 4097.0 * h73;
    float hi77 = c76 - (c76 - h73);
    float lo78 = h73 - hi77;
    float p79 = h73 * h28;
    float e80 = ((hi77 * hi32 - p79) + hi77 * lo33 + lo78 * hi32) + lo78 * lo33;
    e80 = e80 + (l74 * h28 + h73 * l29);
    float h81 = p79 + e80;
    float b83 = h81 - p79;
    float l82 = (p79 - (h81 - b83)) + (e80 - b83);
    float s84 = h81 + 0.0013888889225199819;
    float b86 = s84 - h81;
    float e85 = (h81 - (s84 - b86)) + (0.0013888889225199819 - b86);
    e85 = e85 + (l82 + -3.1829535535043973e-11);
    float h87 = s84 + e85;
    float b89 = h87 - s84;
    float l88 = (s84 - (h87 - b89)) + (e85 - b89);
    float c90 = 4097.0 * h87;
    float hi91 = c90 - (c90 - h87);
    float lo92 = h87 - hi91;
    float p93 = h87 * h28;
    float e94 = ((hi91 * hi32 - p93) + hi91 * lo33 + lo92 * hi32) + lo92 * lo33;
    e94 = e94 + (l88 * h28 + h87 * l29);
    float h95 = p93 + e94;
    float b97 = h95 - p93;
    float l96 = (p93 - (h95 - b97)) + (e94 - b97);
    float s98 = h95 + 0.008333333767950535;
    float b100 = s98 - h95;
    float e99 = (h95 - (s98 - b100)) + (0.008333333767950535 - b100);
    e99 = e99 + (l96 + -4.1299322295351715e-10);
    float h101 = s98 + e99;
    float b103 = h101 - s98;
    float l102 = (s98 - (h101 - b103)) + (e99 - b103);
    float c104 = 4097.0 * h101;
    float hi105 = c104 - (c104 - h101);
    float lo106 = h101 - hi105;
    float p107 = h101 * h28;
    float e108 = ((hi105 * hi32 - p107) + hi105 * lo33 + lo106 * hi32) + lo106 * lo33;
    e108 = e108 + (l102 * h28 + h101 * l29);
    float h109 = p107 + e108;
    float b111 = h109 - p107;
    float l110 = (p107 - (h109 - b111)) + (e108 - b111);
    float s112 = h109 + 0.0416666679084301;
    float b114 = s112 - h109;
    float e113 = (h109 - (s112 - b114)) + (0.0416666679084301 - b114);
    e113 = e113 + (l110 + -1.241780012151139e-09);
    float h115 = s112 + e113;
    float b117 = h115 - s112;
    float l116 = (s112 - (h115 - b117)) + (e113 - b117);
    float c118 = 4097.0 * h115;
    float hi119 = c118 - (c118 - h115);
    float lo120 = h115 - hi119;
    float p121 = h115 * h28;
    float e122 = ((hi119 * hi32 - p121) + hi119 * lo33 + lo120 * hi32) + lo120 * lo33;
    e122 = e122 + (l116 * h28 + h115 * l29);
    float h123 = p121 + e122;
    float b125 = h123 - p121;
    float l124 = (p121 - (h123 - b125)) + (e122 - b125);
    float s126 = h123 + 0.1666666716337204;
    float b128 = s126 - h123;
    float e127 = (h123 - (s126 - b128)) + (0.1666666716337204 - b128);
    e127 = e127 + (l124 + -4.967252387189092e-09);
    float h129 = s126 + e127;
    float b131 = h129 - s126;
    float l130 = (s126 - (h129 - b131)) + (e127 - b131);
    float c132 = 4097.0 * h129;
    float hi133 = c132 - (c132 - h129);
    float lo134 = h129 - hi133;
    float p135 = h129 * h28;
    float e136 = ((hi133 * hi32 - p135) + hi133 * lo33 + lo134 * hi32) + lo134 * lo33;
    e136 = e136 + (l130 * h28 + h129 * l29);
    float h137 = p135 + e136;
    float b139 = h137 - p135;
    float l138 = (p135 - (h137 - b139)) + (e136 - b139);
    float s140 = h137 + 0.5;
    float b142 = s140 - h137;
    float e141 = (h137 - (s140 - b142)) + (0.5 - b142);
    e141 = e141 + (l138 + 0.0);
    float h143 = s140 + e141;
    float b145 = h143 - s140;
    float l144 = (s140 - (h143 - b145)) + (e141 - b145);
    float c146 = 4097.0 * h28;
    float hi147 = c146 - (c146 - h28);
    float lo148 = h28 - hi147;
    float c149 = 4097.0 * h28;
    float hi150 = c149 - (c149 - h28);
    float lo151 = h28 - hi150;
    float p152 = h28 * h28;
    float e153 = ((hi147 * hi150 - p152) + hi147 * lo151 + lo148 * hi150) + lo148 * lo151;
    e153 = e153 + (l29 * h28 + h28 * l29);
    float h154 = p152 + e153;
    float b156 = h154 - p152;
    float l155 = (p152 - (h154 - b156)) + (e153 - b156);
    float c157 = 4097.0 * h154;
    float hi158 = c157 - (c157 - h154);
    float lo159 = h154 - hi158;
    float c160 = 4097.0 * h143;
    float hi161 = c160 - (c160 - h143);
    float lo162 = h143 - hi161;
    float p163 = h154 * h143;
    float e164 = ((hi158 * hi161 - p163) + hi158 * lo162 + lo159 * hi161) + lo159 * lo162;
    e164 = e164 + (l155 * h143 + h154 * l144);
    float h165 = p163 + e164;
    float b167 = h165 - p163;
    float l166 = (p163 - (h165 - b167)) + (e164 - b167);
    float s168 = 1.0 + h28;
    float b170 = s168 - 1.0;
    float e169 = (1.0 - (s168 - b170)) + (h28 - b170);
    e169 = e169 + (0.0 + l29);
    float h171 = s168 + e169;
    float b173 = h171 - s168;
    float l172 = (s168 - (h171 - b173)) + (e169 - b173);
    float s174 = h171 + h165;
    float b176 = s174 - h171;
    float e175 = (h171 - (s174 - b176)) + (h165 - b176);
    e175 = e175 + (l172 + l166);
    float h177 = s174 + e175;
    float b179 = h177 - s174;
    float l178 = (s174 - (h177 - b179)) + (e175 - b179);
    float res180 = xcSfDetRound32(h177, l178, k3);
    return res180;
    }

float xcFdetExp(float x)
    {
    return xcFdetExpX(x, 0.0);
    }

float xcFdetLn(float x)
    {
    u32 b = xcF32Bits(x);
    if (b == (u32)0 || b == (u32)0x80000000) return xcF32FromBits((u32)0xFF800000);
    if ((b & (u32)0x7FFFFFFF) > (u32)0x7F800000) return xcF32FromBits((u32)0x7FC00000);
    if (b == (u32)0x7F800000) return x;
    if ((b & (u32)0x80000000) != (u32)0) return xcF32FromBits((u32)0x7FC00000);
    u32 b1 = xcF32Bits(x);
    u32 ex = b1 >> (u32)23;
    i32 k;
    u32 mant;
    if (ex != (u32)0)
        {
        k = (i32)ex - (i32)127;
        mant = (b1 & (u32)0x7FFFFF) | (u32)0x800000;
        }
    else
        {
        u32 t = b1 & (u32)0x7FFFFF;
        i32 sh = (i32)0;
        while ((t & (u32)0x800000) == (u32)0)
            {
            t = t << (u32)1;
            sh = sh + (i32)1;
            }
        mant = t;
        k = (i32)0 - (i32)126 - sh;
        }
    float m = 0.0;
    if (mant >= (u32)11863284)
        {
        m = (float)mant * 5.9604644775390625e-08;
        k = k + (i32)1;
        }
    else
        m = (float)mant * 1.1920928955078125e-07;
    float a2 = m - 1.0;
    float dh3 = m + 1.0;
    float b5 = dh3 - m;
    float dl4 = (m - (dh3 - b5)) + (1.0 - b5);
    float q6 = a2 / dh3;
    float c7 = 4097.0 * dh3;
    float hi8 = c7 - (c7 - dh3);
    float lo9 = dh3 - hi8;
    float c10 = 4097.0 * q6;
    float hi11 = c10 - (c10 - q6);
    float lo12 = q6 - hi11;
    float p13 = dh3 * q6;
    float e14 = ((hi8 * hi11 - p13) + hi8 * lo12 + lo9 * hi11) + lo9 * lo12;
    e14 = e14 + (dl4 * q6 + dh3 * 0.0);
    float h15 = p13 + e14;
    float b17 = h15 - p13;
    float l16 = (p13 - (h15 - b17)) + (e14 - b17);
    float nh18 = -h15;
    float nl19 = -l16;
    float s20 = a2 + nh18;
    float b22 = s20 - a2;
    float e21 = (a2 - (s20 - b22)) + (nh18 - b22);
    e21 = e21 + (0.0 + nl19);
    float h23 = s20 + e21;
    float b25 = h23 - s20;
    float l24 = (s20 - (h23 - b25)) + (e21 - b25);
    float q26 = h23 / dh3;
    float q27 = l24 / dh3;
    float s28 = q6 + q26;
    float b30 = s28 - q6;
    float e29 = (q6 - (s28 - b30)) + (q26 - b30);
    e29 = e29 + (0.0 + 0.0);
    float h31 = s28 + e29;
    float b33 = h31 - s28;
    float l32 = (s28 - (h31 - b33)) + (e29 - b33);
    float s34 = h31 + q27;
    float b36 = s34 - h31;
    float e35 = (h31 - (s34 - b36)) + (q27 - b36);
    e35 = e35 + (l32 + 0.0);
    float h37 = s34 + e35;
    float b39 = h37 - s34;
    float l38 = (s34 - (h37 - b39)) + (e35 - b39);
    float c40 = 4097.0 * h37;
    float hi41 = c40 - (c40 - h37);
    float lo42 = h37 - hi41;
    float c43 = 4097.0 * h37;
    float hi44 = c43 - (c43 - h37);
    float lo45 = h37 - hi44;
    float p46 = h37 * h37;
    float e47 = ((hi41 * hi44 - p46) + hi41 * lo45 + lo42 * hi44) + lo42 * lo45;
    e47 = e47 + (l38 * h37 + h37 * l38);
    float h48 = p46 + e47;
    float b50 = h48 - p46;
    float l49 = (p46 - (h48 - b50)) + (e47 - b50);
    float c51 = 4097.0 * h48;
    float hi52 = c51 - (c51 - h48);
    float lo53 = h48 - hi52;
    float c54 = 4097.0 * 0.08418906480073929;
    float hi55 = c54 - (c54 - 0.08418906480073929);
    float lo56 = 0.08418906480073929 - hi55;
    float p57 = 0.08418906480073929 * h48;
    float e58 = ((hi55 * hi52 - p57) + hi55 * lo53 + lo56 * hi52) + lo56 * lo53;
    e58 = e58 + (3.0437539155769855e-09 * h48 + 0.08418906480073929 * l49);
    float h59 = p57 + e58;
    float b61 = h59 - p57;
    float l60 = (p57 - (h59 - b61)) + (e58 - b61);
    float s62 = h59 + 0.090609610080719;
    float b64 = s62 - h59;
    float e63 = (h59 - (s62 - b64)) + (0.090609610080719 - b64);
    e63 = e63 + (l60 + -6.125078222396496e-11);
    float h65 = s62 + e63;
    float b67 = h65 - s62;
    float l66 = (s62 - (h65 - b67)) + (e63 - b67);
    float c68 = 4097.0 * h65;
    float hi69 = c68 - (c68 - h65);
    float lo70 = h65 - hi69;
    float p71 = h65 * h48;
    float e72 = ((hi69 * hi52 - p71) + hi69 * lo53 + lo70 * hi52) + lo70 * lo53;
    e72 = e72 + (l66 * h48 + h65 * l49);
    float h73 = p71 + e72;
    float b75 = h73 - p71;
    float l74 = (p71 - (h73 - b75)) + (e72 - b75);
    float s76 = h73 + 0.1111171767115593;
    float b78 = s76 - h73;
    float e77 = (h73 - (s76 - b78)) + (0.1111171767115593 - b78);
    e77 = e77 + (l74 + -2.1045183373757936e-09);
    float h79 = s76 + e77;
    float b81 = h79 - s76;
    float l80 = (s76 - (h79 - b81)) + (e77 - b81);
    float c82 = 4097.0 * h79;
    float hi83 = c82 - (c82 - h79);
    float lo84 = h79 - hi83;
    float p85 = h79 * h48;
    float e86 = ((hi83 * hi52 - p85) + hi83 * lo53 + lo84 * hi52) + lo84 * lo53;
    e86 = e86 + (l80 * h48 + h79 * l49);
    float h87 = p85 + e86;
    float b89 = h87 - p85;
    float l88 = (p85 - (h87 - b89)) + (e86 - b89);
    float s90 = h87 + 0.14285707473754883;
    float b92 = s90 - h87;
    float e91 = (h87 - (s90 - b92)) + (0.14285707473754883 - b92);
    e91 = e91 + (l88 + 5.342329245650035e-09);
    float h93 = s90 + e91;
    float b95 = h93 - s90;
    float l94 = (s90 - (h93 - b95)) + (e91 - b95);
    float c96 = 4097.0 * h93;
    float hi97 = c96 - (c96 - h93);
    float lo98 = h93 - hi97;
    float p99 = h93 * h48;
    float e100 = ((hi97 * hi52 - p99) + hi97 * lo53 + lo98 * hi52) + lo98 * lo53;
    e100 = e100 + (l94 * h48 + h93 * l49);
    float h101 = p99 + e100;
    float b103 = h101 - p99;
    float l102 = (p99 - (h101 - b103)) + (e100 - b103);
    float s104 = h101 + 0.20000000298023224;
    float b106 = s104 - h101;
    float e105 = (h101 - (s104 - b106)) + (0.20000000298023224 - b106);
    e105 = e105 + (l102 + -2.671366905460104e-09);
    float h107 = s104 + e105;
    float b109 = h107 - s104;
    float l108 = (s104 - (h107 - b109)) + (e105 - b109);
    float c110 = 4097.0 * h107;
    float hi111 = c110 - (c110 - h107);
    float lo112 = h107 - hi111;
    float p113 = h107 * h48;
    float e114 = ((hi111 * hi52 - p113) + hi111 * lo53 + lo112 * hi52) + lo112 * lo53;
    e114 = e114 + (l108 * h48 + h107 * l49);
    float h115 = p113 + e114;
    float b117 = h115 - p113;
    float l116 = (p113 - (h115 - b117)) + (e114 - b117);
    float s118 = h115 + 0.3333333432674408;
    float b120 = s118 - h115;
    float e119 = (h115 - (s118 - b120)) + (0.3333333432674408 - b120);
    e119 = e119 + (l116 + -9.934676192813185e-09);
    float h121 = s118 + e119;
    float b123 = h121 - s118;
    float l122 = (s118 - (h121 - b123)) + (e119 - b123);
    float c124 = 4097.0 * h121;
    float hi125 = c124 - (c124 - h121);
    float lo126 = h121 - hi125;
    float p127 = h121 * h48;
    float e128 = ((hi125 * hi52 - p127) + hi125 * lo53 + lo126 * hi52) + lo126 * lo53;
    e128 = e128 + (l122 * h48 + h121 * l49);
    float h129 = p127 + e128;
    float b131 = h129 - p127;
    float l130 = (p127 - (h129 - b131)) + (e128 - b131);
    float s132 = h129 + 1.0;
    float b134 = s132 - h129;
    float e133 = (h129 - (s132 - b134)) + (1.0 - b134);
    e133 = e133 + (l130 + 1.7100577442038639e-16);
    float h135 = s132 + e133;
    float b137 = h135 - s132;
    float l136 = (s132 - (h135 - b137)) + (e133 - b137);
    float h138 = h135 * 2.0;
    float l139 = l136 * 2.0;
    float c140 = 4097.0 * h37;
    float hi141 = c140 - (c140 - h37);
    float lo142 = h37 - hi141;
    float c143 = 4097.0 * h138;
    float hi144 = c143 - (c143 - h138);
    float lo145 = h138 - hi144;
    float p146 = h37 * h138;
    float e147 = ((hi141 * hi144 - p146) + hi141 * lo145 + lo142 * hi144) + lo142 * lo145;
    e147 = e147 + (l38 * h138 + h37 * l139);
    float h148 = p146 + e147;
    float b150 = h148 - p146;
    float l149 = (p146 - (h148 - b150)) + (e147 - b150);
    float kf151 = (float)k;
    float p152 = kf151 * 0.693145751953125;
    float c156 = 4097.0 * kf151;
    float hi157 = c156 - (c156 - kf151);
    float lo158 = kf151 - hi157;
    float p153 = kf151 * 1.428606765330187e-06;
    float e154 = ((hi157 * 1.428606765797138e-06 - p153) + hi157 * -4.669508405562953e-13 + lo158 * 1.428606765797138e-06) + lo158 * -4.669508405562953e-13;
    float p155 = kf151 * 5.497923148104107e-14;
    float s159 = p152 + p153;
    float b160 = s159 - p152;
    float e161 = (p152 - (s159 - b160)) + (p153 - b160);
    e161 = e161 + e154;
    float kh162 = s159 + e161;
    float b164 = kh162 - s159;
    float kl163 = (s159 - (kh162 - b164)) + (e161 - b164);
    float s165 = kh162 + p155;
    float b167 = s165 - kh162;
    float e166 = (kh162 - (s165 - b167)) + (p155 - b167);
    e166 = e166 + (kl163 + 0.0);
    float h168 = s165 + e166;
    float b170 = h168 - s165;
    float l169 = (s165 - (h168 - b170)) + (e166 - b170);
    float s171 = h148 + h168;
    float b173 = s171 - h148;
    float e172 = (h148 - (s171 - b173)) + (h168 - b173);
    e172 = e172 + (l149 + l169);
    float h174 = s171 + e172;
    float b176 = h174 - s171;
    float l175 = (s171 - (h174 - b176)) + (e172 - b176);
    float res177 = xcSfDetRound32(h174, l175, (i32)0);
    return res177;
    }
float xcFdetTanh(float x)
    {
    u32 b = xcF32Bits(x);
    u32 sign = b & (u32)0x80000000;
    u32 ab = b & (u32)0x7FFFFFFF;
    if (ab > (u32)0x7F800000) return xcF32FromBits((u32)0x7FC00000);
    if (ab == (u32)0x7F800000) return xcF32FromBits(sign | (u32)0x3F800000);
    float ax = xcF32FromBits(ab);
    if (ax < 1.4901161193847656e-08) return xcF32FromBits(b);
    if (ax > 9.02) return xcF32FromBits(sign | (u32)0x3F800000);
    if (ax < 0.000244140625)
        {
        float c1 = 4097.0 * ax;
        float hi2 = c1 - (c1 - ax);
        float lo3 = ax - hi2;
        float c4 = 4097.0 * ax;
        float hi5 = c4 - (c4 - ax);
        float lo6 = ax - hi5;
        float p7 = ax * ax;
        float e8 = ((hi2 * hi5 - p7) + hi2 * lo6 + lo3 * hi5) + lo3 * lo6;
        e8 = e8 + (0.0 * ax + ax * 0.0);
        float h9 = p7 + e8;
        float b11 = h9 - p7;
        float l10 = (p7 - (h9 - b11)) + (e8 - b11);
        float c12 = 4097.0 * h9;
        float hi13 = c12 - (c12 - h9);
        float lo14 = h9 - hi13;
        float c15 = 4097.0 * ax;
        float hi16 = c15 - (c15 - ax);
        float lo17 = ax - hi16;
        float p18 = h9 * ax;
        float e19 = ((hi13 * hi16 - p18) + hi13 * lo17 + lo14 * hi16) + lo14 * lo17;
        e19 = e19 + (l10 * ax + h9 * 0.0);
        float h20 = p18 + e19;
        float b22 = h20 - p18;
        float l21 = (p18 - (h20 - b22)) + (e19 - b22);
        float c23 = 4097.0 * h20;
        float hi24 = c23 - (c23 - h20);
        float lo25 = h20 - hi24;
        float c26 = 4097.0 * -0.3333333432674408;
        float hi27 = c26 - (c26 - -0.3333333432674408);
        float lo28 = -0.3333333432674408 - hi27;
        float p29 = h20 * -0.3333333432674408;
        float e30 = ((hi24 * hi27 - p29) + hi24 * lo28 + lo25 * hi27) + lo25 * lo28;
        e30 = e30 + (l21 * -0.3333333432674408 + h20 * 9.934107758624577e-09);
        float h31 = p29 + e30;
        float b33 = h31 - p29;
        float l32 = (p29 - (h31 - b33)) + (e30 - b33);
        float s34 = ax + h31;
        float b36 = s34 - ax;
        float e35 = (ax - (s34 - b36)) + (h31 - b36);
        e35 = e35 + (0.0 + l32);
        float h37 = s34 + e35;
        float b39 = h37 - s34;
        float l38 = (s34 - (h37 - b39)) + (e35 - b39);
        float sres40 = xcSfDetRound32(h37, l38, (i32)0);
        return xcF32FromBits(xcF32Bits(sres40) | sign);
        }
    float y41 = -2.0 * ax;
    float t42 = y41 * 1.4426950216293335;
    float kf43 = (t42 + 12582912.0) - 12582912.0;
    i32 k44 = (i32)kf43;
    float p45 = kf43 * 0.693145751953125;
    float c49 = 4097.0 * kf43;
    float hi50 = c49 - (c49 - kf43);
    float lo51 = kf43 - hi50;
    float p46 = kf43 * 1.428606765330187e-06;
    float e47 = ((hi50 * 1.428606765797138e-06 - p46) + hi50 * -4.669508405562953e-13 + lo51 * 1.428606765797138e-06) + lo51 * -4.669508405562953e-13;
    float p48 = kf43 * 5.497923148104107e-14;
    float s52 = p45 + p46;
    float b53 = s52 - p45;
    float e54 = (p45 - (s52 - b53)) + (p46 - b53);
    e54 = e54 + e47;
    float kh55 = s52 + e54;
    float b57 = kh55 - s52;
    float kl56 = (s52 - (kh55 - b57)) + (e54 - b57);
    float s58 = kh55 + p48;
    float b60 = s58 - kh55;
    float e59 = (kh55 - (s58 - b60)) + (p48 - b60);
    e59 = e59 + (kl56 + 0.0);
    float h61 = s58 + e59;
    float b63 = h61 - s58;
    float l62 = (s58 - (h61 - b63)) + (e59 - b63);
    float nh64 = -h61;
    float nl65 = -l62;
    float s66 = y41 + nh64;
    float b68 = s66 - y41;
    float e67 = (y41 - (s66 - b68)) + (nh64 - b68);
    e67 = e67 + (0.0 + nl65);
    float h69 = s66 + e67;
    float b71 = h69 - s66;
    float l70 = (s66 - (h69 - b71)) + (e67 - b71);
    float c72 = 4097.0 * h69;
    float hi73 = c72 - (c72 - h69);
    float lo74 = h69 - hi73;
    float c75 = 4097.0 * 2.7614919417828787e-07;
    float hi76 = c75 - (c75 - 2.7614919417828787e-07);
    float lo77 = 2.7614919417828787e-07 - hi76;
    float p78 = 2.7614919417828787e-07 * h69;
    float e79 = ((hi76 * hi73 - p78) + hi76 * lo74 + lo77 * hi73) + lo77 * lo74;
    e79 = e79 + (-5.000544977959908e-15 * h69 + 2.7614919417828787e-07 * l70);
    float h80 = p78 + e79;
    float b82 = h80 - p78;
    float l81 = (p78 - (h80 - b82)) + (e79 - b82);
    float s83 = h80 + 2.7626449536910513e-06;
    float b85 = s83 - h80;
    float e84 = (h80 - (s83 - b85)) + (2.7626449536910513e-06 - b85);
    e84 = e84 + (l81 + 9.535919959485079e-14);
    float h86 = s83 + e84;
    float b88 = h86 - s83;
    float l87 = (s83 - (h86 - b88)) + (e84 - b88);
    float c89 = 4097.0 * h86;
    float hi90 = c89 - (c89 - h86);
    float lo91 = h86 - hi90;
    float p92 = h86 * h69;
    float e93 = ((hi90 * hi73 - p92) + hi90 * lo74 + lo91 * hi73) + lo91 * lo74;
    e93 = e93 + (l87 * h69 + h86 * l70);
    float h94 = p92 + e93;
    float b96 = h94 - p92;
    float l95 = (p92 - (h94 - b96)) + (e93 - b96);
    float s97 = h94 + 2.48015348915942e-05;
    float b99 = s97 - h94;
    float e98 = (h94 - (s97 - b99)) + (2.48015348915942e-05 - b99);
    e98 = e98 + (l95 + -5.265445740011698e-13);
    float h100 = s97 + e98;
    float b102 = h100 - s97;
    float l101 = (s97 - (h100 - b102)) + (e98 - b102);
    float c103 = 4097.0 * h100;
    float hi104 = c103 - (c103 - h100);
    float lo105 = h100 - hi104;
    float p106 = h100 * h69;
    float e107 = ((hi104 * hi73 - p106) + hi104 * lo74 + lo105 * hi73) + lo105 * lo74;
    e107 = e107 + (l101 * h69 + h100 * l70);
    float h108 = p106 + e107;
    float b110 = h108 - p106;
    float l109 = (p106 - (h108 - b110)) + (e107 - b110);
    float s111 = h108 + 0.00019841206085402519;
    float b113 = s111 - h108;
    float e112 = (h108 - (s111 - b113)) + (0.00019841206085402519 - b113);
    e112 = e112 + (l109 + 2.1796640013727053e-12);
    float h114 = s111 + e112;
    float b116 = h114 - s111;
    float l115 = (s111 - (h114 - b116)) + (e112 - b116);
    float c117 = 4097.0 * h114;
    float hi118 = c117 - (c117 - h114);
    float lo119 = h114 - hi118;
    float p120 = h114 * h69;
    float e121 = ((hi118 * hi73 - p120) + hi118 * lo74 + lo119 * hi73) + lo119 * lo74;
    e121 = e121 + (l115 * h69 + h114 * l70);
    float h122 = p120 + e121;
    float b124 = h122 - p120;
    float l123 = (p120 - (h122 - b124)) + (e121 - b124);
    float s125 = h122 + 0.0013888889225199819;
    float b127 = s125 - h122;
    float e126 = (h122 - (s125 - b127)) + (0.0013888889225199819 - b127);
    e126 = e126 + (l123 + -3.1829535535043973e-11);
    float h128 = s125 + e126;
    float b130 = h128 - s125;
    float l129 = (s125 - (h128 - b130)) + (e126 - b130);
    float c131 = 4097.0 * h128;
    float hi132 = c131 - (c131 - h128);
    float lo133 = h128 - hi132;
    float p134 = h128 * h69;
    float e135 = ((hi132 * hi73 - p134) + hi132 * lo74 + lo133 * hi73) + lo133 * lo74;
    e135 = e135 + (l129 * h69 + h128 * l70);
    float h136 = p134 + e135;
    float b138 = h136 - p134;
    float l137 = (p134 - (h136 - b138)) + (e135 - b138);
    float s139 = h136 + 0.008333333767950535;
    float b141 = s139 - h136;
    float e140 = (h136 - (s139 - b141)) + (0.008333333767950535 - b141);
    e140 = e140 + (l137 + -4.1299322295351715e-10);
    float h142 = s139 + e140;
    float b144 = h142 - s139;
    float l143 = (s139 - (h142 - b144)) + (e140 - b144);
    float c145 = 4097.0 * h142;
    float hi146 = c145 - (c145 - h142);
    float lo147 = h142 - hi146;
    float p148 = h142 * h69;
    float e149 = ((hi146 * hi73 - p148) + hi146 * lo74 + lo147 * hi73) + lo147 * lo74;
    e149 = e149 + (l143 * h69 + h142 * l70);
    float h150 = p148 + e149;
    float b152 = h150 - p148;
    float l151 = (p148 - (h150 - b152)) + (e149 - b152);
    float s153 = h150 + 0.0416666679084301;
    float b155 = s153 - h150;
    float e154 = (h150 - (s153 - b155)) + (0.0416666679084301 - b155);
    e154 = e154 + (l151 + -1.241780012151139e-09);
    float h156 = s153 + e154;
    float b158 = h156 - s153;
    float l157 = (s153 - (h156 - b158)) + (e154 - b158);
    float c159 = 4097.0 * h156;
    float hi160 = c159 - (c159 - h156);
    float lo161 = h156 - hi160;
    float p162 = h156 * h69;
    float e163 = ((hi160 * hi73 - p162) + hi160 * lo74 + lo161 * hi73) + lo161 * lo74;
    e163 = e163 + (l157 * h69 + h156 * l70);
    float h164 = p162 + e163;
    float b166 = h164 - p162;
    float l165 = (p162 - (h164 - b166)) + (e163 - b166);
    float s167 = h164 + 0.1666666716337204;
    float b169 = s167 - h164;
    float e168 = (h164 - (s167 - b169)) + (0.1666666716337204 - b169);
    e168 = e168 + (l165 + -4.967252387189092e-09);
    float h170 = s167 + e168;
    float b172 = h170 - s167;
    float l171 = (s167 - (h170 - b172)) + (e168 - b172);
    float c173 = 4097.0 * h170;
    float hi174 = c173 - (c173 - h170);
    float lo175 = h170 - hi174;
    float p176 = h170 * h69;
    float e177 = ((hi174 * hi73 - p176) + hi174 * lo74 + lo175 * hi73) + lo175 * lo74;
    e177 = e177 + (l171 * h69 + h170 * l70);
    float h178 = p176 + e177;
    float b180 = h178 - p176;
    float l179 = (p176 - (h178 - b180)) + (e177 - b180);
    float s181 = h178 + 0.5;
    float b183 = s181 - h178;
    float e182 = (h178 - (s181 - b183)) + (0.5 - b183);
    e182 = e182 + (l179 + 0.0);
    float h184 = s181 + e182;
    float b186 = h184 - s181;
    float l185 = (s181 - (h184 - b186)) + (e182 - b186);
    float c187 = 4097.0 * h69;
    float hi188 = c187 - (c187 - h69);
    float lo189 = h69 - hi188;
    float c190 = 4097.0 * h69;
    float hi191 = c190 - (c190 - h69);
    float lo192 = h69 - hi191;
    float p193 = h69 * h69;
    float e194 = ((hi188 * hi191 - p193) + hi188 * lo192 + lo189 * hi191) + lo189 * lo192;
    e194 = e194 + (l70 * h69 + h69 * l70);
    float h195 = p193 + e194;
    float b197 = h195 - p193;
    float l196 = (p193 - (h195 - b197)) + (e194 - b197);
    float c198 = 4097.0 * h195;
    float hi199 = c198 - (c198 - h195);
    float lo200 = h195 - hi199;
    float c201 = 4097.0 * h184;
    float hi202 = c201 - (c201 - h184);
    float lo203 = h184 - hi202;
    float p204 = h195 * h184;
    float e205 = ((hi199 * hi202 - p204) + hi199 * lo203 + lo200 * hi202) + lo200 * lo203;
    e205 = e205 + (l196 * h184 + h195 * l185);
    float h206 = p204 + e205;
    float b208 = h206 - p204;
    float l207 = (p204 - (h206 - b208)) + (e205 - b208);
    float s209 = h69 + h206;
    float b211 = s209 - h69;
    float e210 = (h69 - (s209 - b211)) + (h206 - b211);
    e210 = e210 + (l70 + l207);
    float h212 = s209 + e210;
    float b214 = h212 - s209;
    float l213 = (s209 - (h212 - b214)) + (e210 - b214);
    float s219 = 1.0 + h69;
    float b221 = s219 - 1.0;
    float e220 = (1.0 - (s219 - b221)) + (h69 - b221);
    e220 = e220 + (0.0 + l70);
    float h222 = s219 + e220;
    float b224 = h222 - s219;
    float l223 = (s219 - (h222 - b224)) + (e220 - b224);
    float s225 = h222 + h206;
    float b227 = s225 - h222;
    float e226 = (h222 - (s225 - b227)) + (h206 - b227);
    e226 = e226 + (l223 + l207);
    float h228 = s225 + e226;
    float b230 = h228 - s225;
    float l229 = (s225 - (h228 - b230)) + (e226 - b230);
    float nh215 = 0.0;
    float nl216 = 0.0;
    float dh217 = 0.0;
    float dl218 = 0.0;
    if (k44 == (i32)0)
        {
        nh215 = -h212;
        nl216 = -l213;
    float s231 = 2.0 + h212;
    float b233 = s231 - 2.0;
    float e232 = (2.0 - (s231 - b233)) + (h212 - b233);
    e232 = e232 + (0.0 + l213);
    float h234 = s231 + e232;
    float b236 = h234 - s231;
    float l235 = (s231 - (h234 - b236)) + (e232 - b236);
        dh217 = h234;
        dl218 = l235;
        }
    else
        {
        float sc237 = xcF32FromBits((u32)(k44 + (i32)127) << (u32)23);
    float h238 = h228 * sc237;
    float l239 = l229 * sc237;
        float nh240 = -h238;
        float nl241 = -l239;
        float s242 = 1.0 + nh240;
        float b244 = s242 - 1.0;
        float e243 = (1.0 - (s242 - b244)) + (nh240 - b244);
        e243 = e243 + (0.0 + nl241);
        float h245 = s242 + e243;
        float b247 = h245 - s242;
        float l246 = (s242 - (h245 - b247)) + (e243 - b247);
        nh215 = h245;
        nl216 = l246;
    float s248 = 1.0 + h238;
    float b250 = s248 - 1.0;
    float e249 = (1.0 - (s248 - b250)) + (h238 - b250);
    e249 = e249 + (0.0 + l239);
    float h251 = s248 + e249;
    float b253 = h251 - s248;
    float l252 = (s248 - (h251 - b253)) + (e249 - b253);
        dh217 = h251;
        dl218 = l252;
        }
    float q254 = nh215 / dh217;
    float c255 = 4097.0 * dh217;
    float hi256 = c255 - (c255 - dh217);
    float lo257 = dh217 - hi256;
    float c258 = 4097.0 * q254;
    float hi259 = c258 - (c258 - q254);
    float lo260 = q254 - hi259;
    float p261 = dh217 * q254;
    float e262 = ((hi256 * hi259 - p261) + hi256 * lo260 + lo257 * hi259) + lo257 * lo260;
    e262 = e262 + (dl218 * q254 + dh217 * 0.0);
    float h263 = p261 + e262;
    float b265 = h263 - p261;
    float l264 = (p261 - (h263 - b265)) + (e262 - b265);
    float nh266 = -h263;
    float nl267 = -l264;
    float s268 = nh215 + nh266;
    float b270 = s268 - nh215;
    float e269 = (nh215 - (s268 - b270)) + (nh266 - b270);
    e269 = e269 + (nl216 + nl267);
    float h271 = s268 + e269;
    float b273 = h271 - s268;
    float l272 = (s268 - (h271 - b273)) + (e269 - b273);
    float q274 = h271 / dh217;
    float q275 = l272 / dh217;
    float s276 = q254 + q274;
    float b278 = s276 - q254;
    float e277 = (q254 - (s276 - b278)) + (q274 - b278);
    e277 = e277 + (0.0 + 0.0);
    float h279 = s276 + e277;
    float b281 = h279 - s276;
    float l280 = (s276 - (h279 - b281)) + (e277 - b281);
    float s282 = h279 + q275;
    float b284 = s282 - h279;
    float e283 = (h279 - (s282 - b284)) + (q275 - b284);
    e283 = e283 + (l280 + 0.0);
    float h285 = s282 + e283;
    float b287 = h285 - s282;
    float l286 = (s282 - (h285 - b287)) + (e283 - b287);
    float res288 = xcSfDetRound32(h285, l286, (i32)0);
    return xcF32FromBits(xcF32Bits(res288) | sign);
    }
float xcFdetPow(float x, float y)
    {
    u32 xb = xcF32Bits(x);
    u32 yb = xcF32Bits(y);
    u32 xabs = xb & (u32)0x7FFFFFFF;
    u32 yabs = yb & (u32)0x7FFFFFFF;
    if (yabs > (u32)0x7F800000) { if (xb == (u32)0x3F800000) return 1.0; return xcF32FromBits((u32)0x7FC00000); }
    if (xabs > (u32)0x7F800000) { if (yabs == (u32)0) return 1.0; return xcF32FromBits((u32)0x7FC00000); }
    if (yabs == (u32)0) return 1.0;
    if (xb == (u32)0x3F800000) return 1.0;
    if (yb == (u32)0x3F800000) return x;
    if (yb == (u32)0xBF800000) return xcSfDetRcp32(x);
    if (yb == (u32)0x7F800000)
        {
        if (xabs == (u32)0x3F800000) return 1.0;
        if (xabs > (u32)0x3F800000) return xcF32FromBits((u32)0x7F800000);
        return 0.0;
        }
    if (yb == (u32)0xFF800000)
        {
        if (xabs == (u32)0x3F800000) return 1.0;
        if (xabs > (u32)0x3F800000) return 0.0;
        return xcF32FromBits((u32)0x7F800000);
        }
    i32 pk = xcSfDetF32Parity(y);
    if (xabs == (u32)0)
        {
        bool neg = (xb & (u32)0x80000000) != (u32)0;
        if (y < 0.0) return xcF32FromBits((pk == (i32)2 && neg) ? (u32)0xFF800000 : (u32)0x7F800000);
        return xcF32FromBits((pk == (i32)2 && neg) ? (u32)0x80000000 : (u32)0);
        }
    if (xabs == (u32)0x7F800000)
        {
        bool neg = (xb & (u32)0x80000000) != (u32)0;
        if (y > 0.0) return xcF32FromBits((pk == (i32)2 && neg) ? (u32)0xFF800000 : (u32)0x7F800000);
        return xcF32FromBits((pk == (i32)2 && neg) ? (u32)0x80000000 : (u32)0);
        }
    bool negRes = false;
    float ax = xcF32FromBits(xabs);
    if ((xb & (u32)0x80000000) != (u32)0)
        {
        if (pk == (i32)0) return xcF32FromBits((u32)0x7FC00000);
        negRes = pk == (i32)2;
        }
    if (yabs < (u32)0x2F800000) return negRes ? -1.0 : 1.0;
    if (ax == 1.0) return negRes ? -1.0 : 1.0;
    i32 ye = (i32)((yb >> (u32)23) & (u32)0xFF) - (i32)127;
    float ym = xcF32FromBits((u32)0x3F800000 | (yb & (u32)0x7FFFFF));
    u32 b1 = xcF32Bits(ax);
    u32 ex = b1 >> (u32)23;
    i32 k;
    u32 mant;
    if (ex != (u32)0)
        {
        k = (i32)ex - (i32)127;
        mant = (b1 & (u32)0x7FFFFF) | (u32)0x800000;
        }
    else
        {
        u32 t = b1 & (u32)0x7FFFFF;
        i32 sh = (i32)0;
        while ((t & (u32)0x800000) == (u32)0)
            {
            t = t << (u32)1;
            sh = sh + (i32)1;
            }
        mant = t;
        k = (i32)0 - (i32)126 - sh;
        }
    float m = 0.0;
    if (mant >= (u32)11863284)
        {
        m = (float)mant * 5.9604644775390625e-08;
        k = k + (i32)1;
        }
    else
        m = (float)mant * 1.1920928955078125e-07;
    float a2 = m - 1.0;
    float dh3 = m + 1.0;
    float b5 = dh3 - m;
    float dl4 = (m - (dh3 - b5)) + (1.0 - b5);
    float q6 = a2 / dh3;
    float c7 = 4097.0 * dh3;
    float hi8 = c7 - (c7 - dh3);
    float lo9 = dh3 - hi8;
    float c10 = 4097.0 * q6;
    float hi11 = c10 - (c10 - q6);
    float lo12 = q6 - hi11;
    float p13 = dh3 * q6;
    float e14 = ((hi8 * hi11 - p13) + hi8 * lo12 + lo9 * hi11) + lo9 * lo12;
    e14 = e14 + (dl4 * q6 + dh3 * 0.0);
    float h15 = p13 + e14;
    float b17 = h15 - p13;
    float l16 = (p13 - (h15 - b17)) + (e14 - b17);
    float nh18 = -h15;
    float nl19 = -l16;
    float s20 = a2 + nh18;
    float b22 = s20 - a2;
    float e21 = (a2 - (s20 - b22)) + (nh18 - b22);
    e21 = e21 + (0.0 + nl19);
    float h23 = s20 + e21;
    float b25 = h23 - s20;
    float l24 = (s20 - (h23 - b25)) + (e21 - b25);
    float q26 = h23 / dh3;
    float q27 = l24 / dh3;
    float s28 = q6 + q26;
    float b30 = s28 - q6;
    float e29 = (q6 - (s28 - b30)) + (q26 - b30);
    e29 = e29 + (0.0 + 0.0);
    float h31 = s28 + e29;
    float b33 = h31 - s28;
    float l32 = (s28 - (h31 - b33)) + (e29 - b33);
    float s34 = h31 + q27;
    float b36 = s34 - h31;
    float e35 = (h31 - (s34 - b36)) + (q27 - b36);
    e35 = e35 + (l32 + 0.0);
    float h37 = s34 + e35;
    float b39 = h37 - s34;
    float l38 = (s34 - (h37 - b39)) + (e35 - b39);
    float c40 = 4097.0 * h37;
    float hi41 = c40 - (c40 - h37);
    float lo42 = h37 - hi41;
    float c43 = 4097.0 * h37;
    float hi44 = c43 - (c43 - h37);
    float lo45 = h37 - hi44;
    float p46 = h37 * h37;
    float e47 = ((hi41 * hi44 - p46) + hi41 * lo45 + lo42 * hi44) + lo42 * lo45;
    e47 = e47 + (l38 * h37 + h37 * l38);
    float h48 = p46 + e47;
    float b50 = h48 - p46;
    float l49 = (p46 - (h48 - b50)) + (e47 - b50);
    float c51 = 4097.0 * h48;
    float hi52 = c51 - (c51 - h48);
    float lo53 = h48 - hi52;
    float c54 = 4097.0 * 0.08418906480073929;
    float hi55 = c54 - (c54 - 0.08418906480073929);
    float lo56 = 0.08418906480073929 - hi55;
    float p57 = 0.08418906480073929 * h48;
    float e58 = ((hi55 * hi52 - p57) + hi55 * lo53 + lo56 * hi52) + lo56 * lo53;
    e58 = e58 + (3.0437539155769855e-09 * h48 + 0.08418906480073929 * l49);
    float h59 = p57 + e58;
    float b61 = h59 - p57;
    float l60 = (p57 - (h59 - b61)) + (e58 - b61);
    float s62 = h59 + 0.090609610080719;
    float b64 = s62 - h59;
    float e63 = (h59 - (s62 - b64)) + (0.090609610080719 - b64);
    e63 = e63 + (l60 + -6.125078222396496e-11);
    float h65 = s62 + e63;
    float b67 = h65 - s62;
    float l66 = (s62 - (h65 - b67)) + (e63 - b67);
    float c68 = 4097.0 * h65;
    float hi69 = c68 - (c68 - h65);
    float lo70 = h65 - hi69;
    float p71 = h65 * h48;
    float e72 = ((hi69 * hi52 - p71) + hi69 * lo53 + lo70 * hi52) + lo70 * lo53;
    e72 = e72 + (l66 * h48 + h65 * l49);
    float h73 = p71 + e72;
    float b75 = h73 - p71;
    float l74 = (p71 - (h73 - b75)) + (e72 - b75);
    float s76 = h73 + 0.1111171767115593;
    float b78 = s76 - h73;
    float e77 = (h73 - (s76 - b78)) + (0.1111171767115593 - b78);
    e77 = e77 + (l74 + -2.1045183373757936e-09);
    float h79 = s76 + e77;
    float b81 = h79 - s76;
    float l80 = (s76 - (h79 - b81)) + (e77 - b81);
    float c82 = 4097.0 * h79;
    float hi83 = c82 - (c82 - h79);
    float lo84 = h79 - hi83;
    float p85 = h79 * h48;
    float e86 = ((hi83 * hi52 - p85) + hi83 * lo53 + lo84 * hi52) + lo84 * lo53;
    e86 = e86 + (l80 * h48 + h79 * l49);
    float h87 = p85 + e86;
    float b89 = h87 - p85;
    float l88 = (p85 - (h87 - b89)) + (e86 - b89);
    float s90 = h87 + 0.14285707473754883;
    float b92 = s90 - h87;
    float e91 = (h87 - (s90 - b92)) + (0.14285707473754883 - b92);
    e91 = e91 + (l88 + 5.342329245650035e-09);
    float h93 = s90 + e91;
    float b95 = h93 - s90;
    float l94 = (s90 - (h93 - b95)) + (e91 - b95);
    float c96 = 4097.0 * h93;
    float hi97 = c96 - (c96 - h93);
    float lo98 = h93 - hi97;
    float p99 = h93 * h48;
    float e100 = ((hi97 * hi52 - p99) + hi97 * lo53 + lo98 * hi52) + lo98 * lo53;
    e100 = e100 + (l94 * h48 + h93 * l49);
    float h101 = p99 + e100;
    float b103 = h101 - p99;
    float l102 = (p99 - (h101 - b103)) + (e100 - b103);
    float s104 = h101 + 0.20000000298023224;
    float b106 = s104 - h101;
    float e105 = (h101 - (s104 - b106)) + (0.20000000298023224 - b106);
    e105 = e105 + (l102 + -2.671366905460104e-09);
    float h107 = s104 + e105;
    float b109 = h107 - s104;
    float l108 = (s104 - (h107 - b109)) + (e105 - b109);
    float c110 = 4097.0 * h107;
    float hi111 = c110 - (c110 - h107);
    float lo112 = h107 - hi111;
    float p113 = h107 * h48;
    float e114 = ((hi111 * hi52 - p113) + hi111 * lo53 + lo112 * hi52) + lo112 * lo53;
    e114 = e114 + (l108 * h48 + h107 * l49);
    float h115 = p113 + e114;
    float b117 = h115 - p113;
    float l116 = (p113 - (h115 - b117)) + (e114 - b117);
    float s118 = h115 + 0.3333333432674408;
    float b120 = s118 - h115;
    float e119 = (h115 - (s118 - b120)) + (0.3333333432674408 - b120);
    e119 = e119 + (l116 + -9.934676192813185e-09);
    float h121 = s118 + e119;
    float b123 = h121 - s118;
    float l122 = (s118 - (h121 - b123)) + (e119 - b123);
    float c124 = 4097.0 * h121;
    float hi125 = c124 - (c124 - h121);
    float lo126 = h121 - hi125;
    float p127 = h121 * h48;
    float e128 = ((hi125 * hi52 - p127) + hi125 * lo53 + lo126 * hi52) + lo126 * lo53;
    e128 = e128 + (l122 * h48 + h121 * l49);
    float h129 = p127 + e128;
    float b131 = h129 - p127;
    float l130 = (p127 - (h129 - b131)) + (e128 - b131);
    float s132 = h129 + 1.0;
    float b134 = s132 - h129;
    float e133 = (h129 - (s132 - b134)) + (1.0 - b134);
    e133 = e133 + (l130 + 1.7100577442038639e-16);
    float h135 = s132 + e133;
    float b137 = h135 - s132;
    float l136 = (s132 - (h135 - b137)) + (e133 - b137);
    float h138 = h135 * 2.0;
    float l139 = l136 * 2.0;
    float c140 = 4097.0 * h37;
    float hi141 = c140 - (c140 - h37);
    float lo142 = h37 - hi141;
    float c143 = 4097.0 * h138;
    float hi144 = c143 - (c143 - h138);
    float lo145 = h138 - hi144;
    float p146 = h37 * h138;
    float e147 = ((hi141 * hi144 - p146) + hi141 * lo145 + lo142 * hi144) + lo142 * lo145;
    e147 = e147 + (l38 * h138 + h37 * l139);
    float h148 = p146 + e147;
    float b150 = h148 - p146;
    float l149 = (p146 - (h148 - b150)) + (e147 - b150);
    float kf151 = (float)k;
    float p152 = kf151 * 0.693145751953125;
    float c156 = 4097.0 * kf151;
    float hi157 = c156 - (c156 - kf151);
    float lo158 = kf151 - hi157;
    float p153 = kf151 * 1.428606765330187e-06;
    float e154 = ((hi157 * 1.428606765797138e-06 - p153) + hi157 * -4.669508405562953e-13 + lo158 * 1.428606765797138e-06) + lo158 * -4.669508405562953e-13;
    float p155 = kf151 * 5.497923148104107e-14;
    float s159 = p152 + p153;
    float b160 = s159 - p152;
    float e161 = (p152 - (s159 - b160)) + (p153 - b160);
    e161 = e161 + e154;
    float kh162 = s159 + e161;
    float b164 = kh162 - s159;
    float kl163 = (s159 - (kh162 - b164)) + (e161 - b164);
    float s165 = kh162 + p155;
    float b167 = s165 - kh162;
    float e166 = (kh162 - (s165 - b167)) + (p155 - b167);
    e166 = e166 + (kl163 + 0.0);
    float h168 = s165 + e166;
    float b170 = h168 - s165;
    float l169 = (s165 - (h168 - b170)) + (e166 - b170);
    float s171 = h148 + h168;
    float b173 = s171 - h148;
    float e172 = (h148 - (s171 - b173)) + (h168 - b173);
    e172 = e172 + (l149 + l169);
    float h174 = s171 + e172;
    float b176 = h174 - s171;
    float l175 = (s171 - (h174 - b176)) + (e172 - b176);
    float c177 = 4097.0 * h174;
    float hi178 = c177 - (c177 - h174);
    float lo179 = h174 - hi178;
    float c180 = 4097.0 * ym;
    float hi181 = c180 - (c180 - ym);
    float lo182 = ym - hi181;
    float p183 = h174 * ym;
    float e184 = ((hi178 * hi181 - p183) + hi178 * lo182 + lo179 * hi181) + lo179 * lo182;
    e184 = e184 + (l175 * ym + h174 * 0.0);
    float h185 = p183 + e184;
    float b187 = h185 - p183;
    float l186 = (p183 - (h185 - b187)) + (e184 - b187);
    if (y < 0.0)
        {
        h185 = -h185;
        l186 = -l186;
        }
    if (ye >= (i32)31)
        {
        if (h185 > 0.0) return xcF32FromBits(negRes ? (u32)0xFF800000 : (u32)0x7F800000);
        return xcF32FromBits(negRes ? (u32)0x80000000 : (u32)0);
        }
    if (ye <= (i32)-50) return 1.0;
    float sc188 = xcF32FromBits((u32)(ye + (i32)127) << (u32)23);
    float xh = h185 * sc188;
    float xl = l186 * sc188;
    float res = xcFdetExpX(xh, xl);
    if (negRes) res = xcF32FromBits(xcF32Bits(res) | (u32)0x80000000);
    return res;
    }
double xcFdetExpX64(double xh, double xl)
    {
    u64 hb = xcSf64Bits(xh);
    if ((hb & (u64)0x7FFFFFFFFFFFFFFF) > (u64)0x7FF0000000000000) return xcSf64FromBits((u64)0x7FF8000000000000);
    if (xh > 760.0d) return xcSf64FromBits((u64)0x7FF0000000000000);
    if (xh < -760.0d) return 0.0d;
    if (xh < 5.551115123125783e-17d && xh > -5.551115123125783e-17d && xl < 5.551115123125783e-17d && xl > -5.551115123125783e-17d) return 1.0d;
    double t1 = xh * 1.4426950408889634d;
    double kf2 = (t1 + 6755399441055744.0d) - 6755399441055744.0d;
    i32 k3 = (i32)kf2;
    double p4 = kf2 * 0.693147180559663d;
    double c8 = 134217729.0 * kf2;
    double hi9 = c8 - (c8 - kf2);
    double lo10 = kf2 - hi9;
    double p5 = kf2 * 2.8235290563031577e-13d;
    double e6 = ((hi9 * 2.8235290836183764e-13 - p5) + hi9 * -2.7315226803670282e-27 + lo10 * 2.8235290836183764e-13) + lo10 * -2.7315226803670282e-27;
    double p7 = kf2 * 1.94704509238075e-31d;
    double s11 = p4 + p5;
    double b12 = s11 - p4;
    double e13 = (p4 - (s11 - b12)) + (p5 - b12);
    e13 = e13 + e6;
    double kh14 = s11 + e13;
    double b16 = kh14 - s11;
    double kl15 = (s11 - (kh14 - b16)) + (e13 - b16);
    double s17 = kh14 + p7;
    double b19 = s17 - kh14;
    double e18 = (kh14 - (s17 - b19)) + (p7 - b19);
    e18 = e18 + (kl15 + 0.0d);
    double h20 = s17 + e18;
    double b22 = h20 - s17;
    double l21 = (s17 - (h20 - b22)) + (e18 - b22);
    double nh23 = -h20;
    double nl24 = -l21;
    double s25 = xh + nh23;
    double b27 = s25 - xh;
    double e26 = (xh - (s25 - b27)) + (nh23 - b27);
    e26 = e26 + (xl + nl24);
    double h28 = s25 + e26;
    double b30 = h28 - s25;
    double l29 = (s25 - (h28 - b30)) + (e26 - b30);
    double c31 = 134217729.0 * h28;
    double hi32 = c31 - (c31 - h28);
    double lo33 = h28 - hi32;
    double c34 = 134217729.0 * 7.659227034253205e-13d;
    double hi35 = c34 - (c34 - 7.659227034253205e-13d);
    double lo36 = 7.659227034253205e-13d - hi35;
    double p37 = 7.659227034253205e-13d * h28;
    double e38 = ((hi35 * hi32 - p37) + hi35 * lo33 + lo36 * hi32) + lo36 * lo33;
    e38 = e38 + (-1.721601735538788e-29d * h28 + 7.659227034253205e-13d * l29);
    double h39 = p37 + e38;
    double b41 = h39 - p37;
    double l40 = (p37 - (h39 - b41)) + (e38 - b41);
    double s42 = h39 + 1.1491255048655451e-11d;
    double b44 = s42 - h39;
    double e43 = (h39 - (s42 - b44)) + (1.1491255048655451e-11d - b44);
    e43 = e43 + (l40 + 7.461186003359502e-28d);
    double h45 = s42 + e43;
    double b47 = h45 - s42;
    double l46 = (s42 - (h45 - b47)) + (e43 - b47);
    double c48 = 134217729.0 * h45;
    double hi49 = c48 - (c48 - h45);
    double lo50 = h45 - hi49;
    double p51 = h45 * h28;
    double e52 = ((hi49 * hi32 - p51) + hi49 * lo33 + lo50 * hi32) + lo50 * lo33;
    e52 = e52 + (l46 * h28 + h45 * l29);
    double h53 = p51 + e52;
    double b55 = h53 - p51;
    double l54 = (p51 - (h53 - b55)) + (e52 - b55);
    double s56 = h53 + 1.605902351265174e-10d;
    double b58 = s56 - h53;
    double e57 = (h53 - (s56 - b58)) + (1.605902351265174e-10d - b58);
    e57 = e57 + (l54 + 4.151299205422718e-27d);
    double h59 = s56 + e57;
    double b61 = h59 - s56;
    double l60 = (s56 - (h59 - b61)) + (e57 - b61);
    double c62 = 134217729.0 * h59;
    double hi63 = c62 - (c62 - h59);
    double lo64 = h59 - hi63;
    double p65 = h59 * h28;
    double e66 = ((hi63 * hi32 - p65) + hi63 * lo33 + lo64 * hi32) + lo64 * lo33;
    e66 = e66 + (l60 * h28 + h59 * l29);
    double h67 = p65 + e66;
    double b69 = h67 - p65;
    double l68 = (p65 - (h67 - b69)) + (e66 - b69);
    double s70 = h67 + 2.087672243267577e-09d;
    double b72 = s70 - h67;
    double e71 = (h67 - (s70 - b72)) + (2.087672243267577e-09d - b72);
    e71 = e71 + (l68 + 1.0984520050351014e-25d);
    double h73 = s70 + e71;
    double b75 = h73 - s70;
    double l74 = (s70 - (h73 - b75)) + (e71 - b75);
    double c76 = 134217729.0 * h73;
    double hi77 = c76 - (c76 - h73);
    double lo78 = h73 - hi77;
    double p79 = h73 * h28;
    double e80 = ((hi77 * hi32 - p79) + hi77 * lo33 + lo78 * hi32) + lo78 * lo33;
    e80 = e80 + (l74 * h28 + h73 * l29);
    double h81 = p79 + e80;
    double b83 = h81 - p79;
    double l82 = (p79 - (h81 - b83)) + (e80 - b83);
    double s84 = h81 + 2.5052108402419037e-08d;
    double b86 = s84 - h81;
    double e85 = (h81 - (s84 - b86)) + (2.5052108402419037e-08d - b86);
    e85 = e85 + (l82 + 5.131061181027592e-25d);
    double h87 = s84 + e85;
    double b89 = h87 - s84;
    double l88 = (s84 - (h87 - b89)) + (e85 - b89);
    double c90 = 134217729.0 * h87;
    double hi91 = c90 - (c90 - h87);
    double lo92 = h87 - hi91;
    double p93 = h87 * h28;
    double e94 = ((hi91 * hi32 - p93) + hi91 * lo33 + lo92 * hi32) + lo92 * lo33;
    e94 = e94 + (l88 * h28 + h87 * l29);
    double h95 = p93 + e94;
    double b97 = h95 - p93;
    double l96 = (p93 - (h95 - b97)) + (e94 - b97);
    double s98 = h95 + 2.755731925285116e-07d;
    double b100 = s98 - h95;
    double e99 = (h95 - (s98 - b100)) + (2.755731925285116e-07d - b100);
    e99 = e99 + (l96 + 1.1022663529781528e-23d);
    double h101 = s98 + e99;
    double b103 = h101 - s98;
    double l102 = (s98 - (h101 - b103)) + (e99 - b103);
    double c104 = 134217729.0 * h101;
    double hi105 = c104 - (c104 - h101);
    double lo106 = h101 - hi105;
    double p107 = h101 * h28;
    double e108 = ((hi105 * hi32 - p107) + hi105 * lo33 + lo106 * hi32) + lo106 * lo33;
    e108 = e108 + (l102 * h28 + h101 * l29);
    double h109 = p107 + e108;
    double b111 = h109 - p107;
    double l110 = (p107 - (h109 - b111)) + (e108 - b111);
    double s112 = h109 + 2.7557319223978612e-06d;
    double b114 = s112 - h109;
    double e113 = (h109 - (s112 - b114)) + (2.7557319223978612e-06d - b114);
    e113 = e113 + (l110 + -1.11331694406557e-22d);
    double h115 = s112 + e113;
    double b117 = h115 - s112;
    double l116 = (s112 - (h115 - b117)) + (e113 - b117);
    double c118 = 134217729.0 * h115;
    double hi119 = c118 - (c118 - h115);
    double lo120 = h115 - hi119;
    double p121 = h115 * h28;
    double e122 = ((hi119 * hi32 - p121) + hi119 * lo33 + lo120 * hi32) + lo120 * lo33;
    e122 = e122 + (l116 * h28 + h115 * l29);
    double h123 = p121 + e122;
    double b125 = h123 - p121;
    double l124 = (p121 - (h123 - b125)) + (e122 - b125);
    double s126 = h123 + 2.4801587301574925e-05d;
    double b128 = s126 - h123;
    double e127 = (h123 - (s126 - b128)) + (2.4801587301574925e-05d - b128);
    e127 = e127 + (l124 + -2.6637473060685003e-23d);
    double h129 = s126 + e127;
    double b131 = h129 - s126;
    double l130 = (s126 - (h129 - b131)) + (e127 - b131);
    double c132 = 134217729.0 * h129;
    double hi133 = c132 - (c132 - h129);
    double lo134 = h129 - hi133;
    double p135 = h129 * h28;
    double e136 = ((hi133 * hi32 - p135) + hi133 * lo33 + lo134 * hi32) + lo134 * lo33;
    e136 = e136 + (l130 * h28 + h129 * l29);
    double h137 = p135 + e136;
    double b139 = h137 - p135;
    double l138 = (p135 - (h137 - b139)) + (e136 - b139);
    double s140 = h137 + 0.00019841269841269844d;
    double b142 = s140 - h137;
    double e141 = (h137 - (s140 - b142)) + (0.00019841269841269844d - b142);
    e141 = e141 + (l138 + -1.2070085469992182e-20d);
    double h143 = s140 + e141;
    double b145 = h143 - s140;
    double l144 = (s140 - (h143 - b145)) + (e141 - b145);
    double c146 = 134217729.0 * h143;
    double hi147 = c146 - (c146 - h143);
    double lo148 = h143 - hi147;
    double p149 = h143 * h28;
    double e150 = ((hi147 * hi32 - p149) + hi147 * lo33 + lo148 * hi32) + lo148 * lo33;
    e150 = e150 + (l144 * h28 + h143 * l29);
    double h151 = p149 + e150;
    double b153 = h151 - p149;
    double l152 = (p149 - (h151 - b153)) + (e150 - b153);
    double s154 = h151 + 0.0013888888888888892d;
    double b156 = s154 - h151;
    double e155 = (h151 - (s154 - b156)) + (0.0013888888888888892d - b156);
    e155 = e155 + (l152 + -1.7140428491319063e-20d);
    double h157 = s154 + e155;
    double b159 = h157 - s154;
    double l158 = (s154 - (h157 - b159)) + (e155 - b159);
    double c160 = 134217729.0 * h157;
    double hi161 = c160 - (c160 - h157);
    double lo162 = h157 - hi161;
    double p163 = h157 * h28;
    double e164 = ((hi161 * hi32 - p163) + hi161 * lo33 + lo162 * hi32) + lo162 * lo33;
    e164 = e164 + (l158 * h28 + h157 * l29);
    double h165 = p163 + e164;
    double b167 = h165 - p163;
    double l166 = (p163 - (h165 - b167)) + (e164 - b167);
    double s168 = h165 + 0.008333333333333333d;
    double b170 = s168 - h165;
    double e169 = (h165 - (s168 - b170)) + (0.008333333333333333d - b170);
    e169 = e169 + (l166 + 1.1553443572729682e-19d);
    double h171 = s168 + e169;
    double b173 = h171 - s168;
    double l172 = (s168 - (h171 - b173)) + (e169 - b173);
    double c174 = 134217729.0 * h171;
    double hi175 = c174 - (c174 - h171);
    double lo176 = h171 - hi175;
    double p177 = h171 * h28;
    double e178 = ((hi175 * hi32 - p177) + hi175 * lo33 + lo176 * hi32) + lo176 * lo33;
    e178 = e178 + (l172 * h28 + h171 * l29);
    double h179 = p177 + e178;
    double b181 = h179 - p177;
    double l180 = (p177 - (h179 - b181)) + (e178 - b181);
    double s182 = h179 + 0.041666666666666664d;
    double b184 = s182 - h179;
    double e183 = (h179 - (s182 - b184)) + (0.041666666666666664d - b184);
    e183 = e183 + (l180 + 2.311029818073028e-18d);
    double h185 = s182 + e183;
    double b187 = h185 - s182;
    double l186 = (s182 - (h185 - b187)) + (e183 - b187);
    double c188 = 134217729.0 * h185;
    double hi189 = c188 - (c188 - h185);
    double lo190 = h185 - hi189;
    double p191 = h185 * h28;
    double e192 = ((hi189 * hi32 - p191) + hi189 * lo33 + lo190 * hi32) + lo190 * lo33;
    e192 = e192 + (l186 * h28 + h185 * l29);
    double h193 = p191 + e192;
    double b195 = h193 - p191;
    double l194 = (p191 - (h193 - b195)) + (e192 - b195);
    double s196 = h193 + 0.16666666666666666d;
    double b198 = s196 - h193;
    double e197 = (h193 - (s196 - b198)) + (0.16666666666666666d - b198);
    e197 = e197 + (l194 + 9.251858680788497e-18d);
    double h199 = s196 + e197;
    double b201 = h199 - s196;
    double l200 = (s196 - (h199 - b201)) + (e197 - b201);
    double c202 = 134217729.0 * h199;
    double hi203 = c202 - (c202 - h199);
    double lo204 = h199 - hi203;
    double p205 = h199 * h28;
    double e206 = ((hi203 * hi32 - p205) + hi203 * lo33 + lo204 * hi32) + lo204 * lo33;
    e206 = e206 + (l200 * h28 + h199 * l29);
    double h207 = p205 + e206;
    double b209 = h207 - p205;
    double l208 = (p205 - (h207 - b209)) + (e206 - b209);
    double s210 = h207 + 0.5d;
    double b212 = s210 - h207;
    double e211 = (h207 - (s210 - b212)) + (0.5d - b212);
    e211 = e211 + (l208 + 2.4185305803166374e-24d);
    double h213 = s210 + e211;
    double b215 = h213 - s210;
    double l214 = (s210 - (h213 - b215)) + (e211 - b215);
    double c216 = 134217729.0 * h28;
    double hi217 = c216 - (c216 - h28);
    double lo218 = h28 - hi217;
    double c219 = 134217729.0 * h28;
    double hi220 = c219 - (c219 - h28);
    double lo221 = h28 - hi220;
    double p222 = h28 * h28;
    double e223 = ((hi217 * hi220 - p222) + hi217 * lo221 + lo218 * hi220) + lo218 * lo221;
    e223 = e223 + (l29 * h28 + h28 * l29);
    double h224 = p222 + e223;
    double b226 = h224 - p222;
    double l225 = (p222 - (h224 - b226)) + (e223 - b226);
    double c227 = 134217729.0 * h224;
    double hi228 = c227 - (c227 - h224);
    double lo229 = h224 - hi228;
    double c230 = 134217729.0 * h213;
    double hi231 = c230 - (c230 - h213);
    double lo232 = h213 - hi231;
    double p233 = h224 * h213;
    double e234 = ((hi228 * hi231 - p233) + hi228 * lo232 + lo229 * hi231) + lo229 * lo232;
    e234 = e234 + (l225 * h213 + h224 * l214);
    double h235 = p233 + e234;
    double b237 = h235 - p233;
    double l236 = (p233 - (h235 - b237)) + (e234 - b237);
    double s238 = 1.0d + h28;
    double b240 = s238 - 1.0d;
    double e239 = (1.0d - (s238 - b240)) + (h28 - b240);
    e239 = e239 + (0.0d + l29);
    double h241 = s238 + e239;
    double b243 = h241 - s238;
    double l242 = (s238 - (h241 - b243)) + (e239 - b243);
    double s244 = h241 + h235;
    double b246 = s244 - h241;
    double e245 = (h241 - (s244 - b246)) + (h235 - b246);
    e245 = e245 + (l242 + l236);
    double h247 = s244 + e245;
    double b249 = h247 - s244;
    double l248 = (s244 - (h247 - b249)) + (e245 - b249);
    double res250 = xcSfDetRound64(h247, l248, k3);
    return res250;
    }

double xcFdetExp64(double x)
    {
    return xcFdetExpX64(x, 0.0d);
    }

double xcFdetLn64(double x)
    {
    u64 b = xcSf64Bits(x);
    if (b == (u64)0 || b == (u64)0x8000000000000000) return xcSf64FromBits((u64)0xFFF0000000000000);
    if ((b & (u64)0x7FFFFFFFFFFFFFFF) > (u64)0x7FF0000000000000) return xcSf64FromBits((u64)0x7FF8000000000000);
    if (b == (u64)0x7FF0000000000000) return x;
    if ((b & (u64)0x8000000000000000) != (u64)0) return xcSf64FromBits((u64)0x7FF8000000000000);
    u64 b1 = xcSf64Bits(x);
    u64 ex = b1 >> (u64)52;
    i32 k;
    u64 mant;
    if (ex != (u64)0)
        {
        k = (i32)ex - (i32)1023;
        mant = (b1 & (u64)0xFFFFFFFFFFFFF) | (u64)0x10000000000000;
        }
    else
        {
        u64 t = b1 & (u64)0xFFFFFFFFFFFFF;
        i32 sh = (i32)0;
        while ((t & (u64)0x10000000000000) == (u64)0)
            {
            t = t << (u64)1;
            sh = sh + (i32)1;
            }
        mant = t;
        k = (i32)0 - (i32)1022 - sh;
        }
    double m = 0.0d;
    if (mant >= (u64)6369051672525773)
        {
        m = (double)mant * 1.1102230246251565e-16d;
        k = k + (i32)1;
        }
    else
        m = (double)mant * 2.220446049250313e-16d;
    double a2 = m - 1.0d;
    double dh3 = m + 1.0d;
    double b5 = dh3 - m;
    double dl4 = (m - (dh3 - b5)) + (1.0d - b5);
    double q6 = a2 / dh3;
    double c7 = 134217729.0 * dh3;
    double hi8 = c7 - (c7 - dh3);
    double lo9 = dh3 - hi8;
    double c10 = 134217729.0 * q6;
    double hi11 = c10 - (c10 - q6);
    double lo12 = q6 - hi11;
    double p13 = dh3 * q6;
    double e14 = ((hi8 * hi11 - p13) + hi8 * lo12 + lo9 * hi11) + lo9 * lo12;
    e14 = e14 + (dl4 * q6 + dh3 * 0.0d);
    double h15 = p13 + e14;
    double b17 = h15 - p13;
    double l16 = (p13 - (h15 - b17)) + (e14 - b17);
    double nh18 = -h15;
    double nl19 = -l16;
    double s20 = a2 + nh18;
    double b22 = s20 - a2;
    double e21 = (a2 - (s20 - b22)) + (nh18 - b22);
    e21 = e21 + (0.0d + nl19);
    double h23 = s20 + e21;
    double b25 = h23 - s20;
    double l24 = (s20 - (h23 - b25)) + (e21 - b25);
    double q26 = h23 / dh3;
    double q27 = l24 / dh3;
    double s28 = q6 + q26;
    double b30 = s28 - q6;
    double e29 = (q6 - (s28 - b30)) + (q26 - b30);
    e29 = e29 + (0.0d + 0.0d);
    double h31 = s28 + e29;
    double b33 = h31 - s28;
    double l32 = (s28 - (h31 - b33)) + (e29 - b33);
    double s34 = h31 + q27;
    double b36 = s34 - h31;
    double e35 = (h31 - (s34 - b36)) + (q27 - b36);
    e35 = e35 + (l32 + 0.0d);
    double h37 = s34 + e35;
    double b39 = h37 - s34;
    double l38 = (s34 - (h37 - b39)) + (e35 - b39);
    double c40 = 134217729.0 * h37;
    double hi41 = c40 - (c40 - h37);
    double lo42 = h37 - hi41;
    double c43 = 134217729.0 * h37;
    double hi44 = c43 - (c43 - h37);
    double lo45 = h37 - hi44;
    double p46 = h37 * h37;
    double e47 = ((hi41 * hi44 - p46) + hi41 * lo45 + lo42 * hi44) + lo42 * lo45;
    e47 = e47 + (l38 * h37 + h37 * l38);
    double h48 = p46 + e47;
    double b50 = h48 - p46;
    double l49 = (p46 - (h48 - b50)) + (e47 - b50);
    double c51 = 134217729.0 * h48;
    double hi52 = c51 - (c51 - h48);
    double lo53 = h48 - hi52;
    double c54 = 134217729.0 * 0.060216411378146276d;
    double hi55 = c54 - (c54 - 0.060216411378146276d);
    double lo56 = 0.060216411378146276d - hi55;
    double p57 = 0.060216411378146276d * h48;
    double e58 = ((hi55 * hi52 - p57) + hi55 * lo53 + lo56 * hi52) + lo56 * lo53;
    e58 = e58 + (-1.5018839289852262e-18d * h48 + 0.060216411378146276d * l49);
    double h59 = p57 + e58;
    double b61 = h59 - p57;
    double l60 = (p57 - (h59 - b61)) + (e58 - b61);
    double s62 = h59 + 0.05833679373233565d;
    double b64 = s62 - h59;
    double e63 = (h59 - (s62 - b64)) + (0.05833679373233565d - b64);
    e63 = e63 + (l60 + 3.0985361814287324e-18d);
    double h65 = s62 + e63;
    double b67 = h65 - s62;
    double l66 = (s62 - (h65 - b67)) + (e63 - b67);
    double c68 = 134217729.0 * h65;
    double hi69 = c68 - (c68 - h65);
    double lo70 = h65 - hi69;
    double p71 = h65 * h48;
    double e72 = ((hi69 * hi52 - p71) + hi69 * lo53 + lo70 * hi52) + lo70 * lo53;
    e72 = e72 + (l66 * h48 + h65 * l49);
    double h73 = p71 + e72;
    double b75 = h73 - p71;
    double l74 = (p71 - (h73 - b75)) + (e72 - b75);
    double s76 = h73 + 0.06668373640944054d;
    double b78 = s76 - h73;
    double e77 = (h73 - (s76 - b78)) + (0.06668373640944054d - b78);
    e77 = e77 + (l74 + -5.722516613108046e-18d);
    double h79 = s76 + e77;
    double b81 = h79 - s76;
    double l80 = (s76 - (h79 - b81)) + (e77 - b81);
    double c82 = 134217729.0 * h79;
    double hi83 = c82 - (c82 - h79);
    double lo84 = h79 - hi83;
    double p85 = h79 * h48;
    double e86 = ((hi83 * hi52 - p85) + hi83 * lo53 + lo84 * hi52) + lo84 * lo53;
    e86 = e86 + (l80 * h48 + h79 * l49);
    double h87 = p85 + e86;
    double b89 = h87 - p85;
    double l88 = (p85 - (h87 - b89)) + (e86 - b89);
    double s90 = h87 + 0.07692271704746934d;
    double b92 = s90 - h87;
    double e91 = (h87 - (s90 - b92)) + (0.07692271704746934d - b92);
    e91 = e91 + (l88 + -4.6716113271148645e-18d);
    double h93 = s90 + e91;
    double b95 = h93 - s90;
    double l94 = (s90 - (h93 - b95)) + (e91 - b95);
    double c96 = 134217729.0 * h93;
    double hi97 = c96 - (c96 - h93);
    double lo98 = h93 - hi97;
    double p99 = h93 * h48;
    double e100 = ((hi97 * hi52 - p99) + hi97 * lo53 + lo98 * hi52) + lo98 * lo53;
    e100 = e100 + (l94 * h48 + h93 * l49);
    double h101 = p99 + e100;
    double b103 = h101 - p99;
    double l102 = (p99 - (h101 - b103)) + (e100 - b103);
    double s104 = h101 + 0.09090909559239412d;
    double b106 = s104 - h101;
    double e105 = (h101 - (s104 - b106)) + (0.09090909559239412d - b106);
    e105 = e105 + (l102 + 1.86028872847512e-18d);
    double h107 = s104 + e105;
    double b109 = h107 - s104;
    double l108 = (s104 - (h107 - b109)) + (e105 - b109);
    double c110 = 134217729.0 * h107;
    double hi111 = c110 - (c110 - h107);
    double lo112 = h107 - hi111;
    double p113 = h107 * h48;
    double e114 = ((hi111 * hi52 - p113) + hi111 * lo53 + lo112 * hi52) + lo112 * lo53;
    e114 = e114 + (l108 * h48 + h107 * l49);
    double h115 = p113 + e114;
    double b117 = h115 - p113;
    double l116 = (p113 - (h115 - b117)) + (e114 - b117);
    double s118 = h115 + 0.11111111107406635d;
    double b120 = s118 - h115;
    double e119 = (h115 - (s118 - b120)) + (0.11111111107406635d - b120);
    e119 = e119 + (l116 + -1.2266064554514597e-18d);
    double h121 = s118 + e119;
    double b123 = h121 - s118;
    double l122 = (s118 - (h121 - b123)) + (e119 - b123);
    double c124 = 134217729.0 * h121;
    double hi125 = c124 - (c124 - h121);
    double lo126 = h121 - hi125;
    double p127 = h121 * h48;
    double e128 = ((hi125 * hi52 - p127) + hi125 * lo53 + lo126 * hi52) + lo126 * lo53;
    e128 = e128 + (l122 * h48 + h121 * l49);
    double h129 = p127 + e128;
    double b131 = h129 - p127;
    double l130 = (p127 - (h129 - b131)) + (e128 - b131);
    double s132 = h129 + 0.142857142857311d;
    double b134 = s132 - h129;
    double e133 = (h129 - (s132 - b134)) + (0.142857142857311d - b134);
    e133 = e133 + (l130 + -7.854933071042028e-18d);
    double h135 = s132 + e133;
    double b137 = h135 - s132;
    double l136 = (s132 - (h135 - b137)) + (e133 - b137);
    double c138 = 134217729.0 * h135;
    double hi139 = c138 - (c138 - h135);
    double lo140 = h135 - hi139;
    double p141 = h135 * h48;
    double e142 = ((hi139 * hi52 - p141) + hi139 * lo53 + lo140 * hi52) + lo140 * lo53;
    e142 = e142 + (l136 * h48 + h135 * l49);
    double h143 = p141 + e142;
    double b145 = h143 - p141;
    double l144 = (p141 - (h143 - b145)) + (e142 - b145);
    double s146 = h143 + 0.19999999999999962d;
    double b148 = s146 - h143;
    double e147 = (h143 - (s146 - b148)) + (0.19999999999999962d - b148);
    e147 = e147 + (l144 + -9.71798612019343e-18d);
    double h149 = s146 + e147;
    double b151 = h149 - s146;
    double l150 = (s146 - (h149 - b151)) + (e147 - b151);
    double c152 = 134217729.0 * h149;
    double hi153 = c152 - (c152 - h149);
    double lo154 = h149 - hi153;
    double p155 = h149 * h48;
    double e156 = ((hi153 * hi52 - p155) + hi153 * lo53 + lo154 * hi52) + lo154 * lo53;
    e156 = e156 + (l150 * h48 + h149 * l49);
    double h157 = p155 + e156;
    double b159 = h157 - p155;
    double l158 = (p155 - (h157 - b159)) + (e156 - b159);
    double s160 = h157 + 0.3333333333333333d;
    double b162 = s160 - h157;
    double e161 = (h157 - (s160 - b162)) + (0.3333333333333333d - b162);
    e161 = e161 + (l158 + 1.8849378521291346e-17d);
    double h163 = s160 + e161;
    double b165 = h163 - s160;
    double l164 = (s160 - (h163 - b165)) + (e161 - b165);
    double c166 = 134217729.0 * h163;
    double hi167 = c166 - (c166 - h163);
    double lo168 = h163 - hi167;
    double p169 = h163 * h48;
    double e170 = ((hi167 * hi52 - p169) + hi167 * lo53 + lo168 * hi52) + lo168 * lo53;
    e170 = e170 + (l164 * h48 + h163 * l49);
    double h171 = p169 + e170;
    double b173 = h171 - p169;
    double l172 = (p169 - (h171 - b173)) + (e170 - b173);
    double s174 = h171 + 1.0d;
    double b176 = s174 - h171;
    double e175 = (h171 - (s174 - b176)) + (1.0d - b176);
    e175 = e175 + (l172 + -5.08885485752566e-23d);
    double h177 = s174 + e175;
    double b179 = h177 - s174;
    double l178 = (s174 - (h177 - b179)) + (e175 - b179);
    double h180 = h177 * 2.0d;
    double l181 = l178 * 2.0d;
    double c182 = 134217729.0 * h37;
    double hi183 = c182 - (c182 - h37);
    double lo184 = h37 - hi183;
    double c185 = 134217729.0 * h180;
    double hi186 = c185 - (c185 - h180);
    double lo187 = h180 - hi186;
    double p188 = h37 * h180;
    double e189 = ((hi183 * hi186 - p188) + hi183 * lo187 + lo184 * hi186) + lo184 * lo187;
    e189 = e189 + (l38 * h180 + h37 * l181);
    double h190 = p188 + e189;
    double b192 = h190 - p188;
    double l191 = (p188 - (h190 - b192)) + (e189 - b192);
    double kf193 = (double)k;
    double p194 = kf193 * 0.693147180559663d;
    double c198 = 134217729.0 * kf193;
    double hi199 = c198 - (c198 - kf193);
    double lo200 = kf193 - hi199;
    double p195 = kf193 * 2.8235290563031577e-13d;
    double e196 = ((hi199 * 2.8235290836183764e-13 - p195) + hi199 * -2.7315226803670282e-27 + lo200 * 2.8235290836183764e-13) + lo200 * -2.7315226803670282e-27;
    double p197 = kf193 * 1.94704509238075e-31d;
    double s201 = p194 + p195;
    double b202 = s201 - p194;
    double e203 = (p194 - (s201 - b202)) + (p195 - b202);
    e203 = e203 + e196;
    double kh204 = s201 + e203;
    double b206 = kh204 - s201;
    double kl205 = (s201 - (kh204 - b206)) + (e203 - b206);
    double s207 = kh204 + p197;
    double b209 = s207 - kh204;
    double e208 = (kh204 - (s207 - b209)) + (p197 - b209);
    e208 = e208 + (kl205 + 0.0d);
    double h210 = s207 + e208;
    double b212 = h210 - s207;
    double l211 = (s207 - (h210 - b212)) + (e208 - b212);
    double s213 = h190 + h210;
    double b215 = s213 - h190;
    double e214 = (h190 - (s213 - b215)) + (h210 - b215);
    e214 = e214 + (l191 + l211);
    double h216 = s213 + e214;
    double b218 = h216 - s213;
    double l217 = (s213 - (h216 - b218)) + (e214 - b218);
    double res219 = xcSfDetRound64(h216, l217, (i32)0);
    return res219;
    }
double xcFdetTanh64(double x)
    {
    u64 b = xcSf64Bits(x);
    u64 sign = b & (u64)0x8000000000000000;
    u64 ab = b & (u64)0x7FFFFFFFFFFFFFFF;
    if (ab > (u64)0x7FF0000000000000) return xcSf64FromBits((u64)0x7FF8000000000000);
    if (ab == (u64)0x7FF0000000000000) return xcSf64FromBits(sign | (u64)0x3FF0000000000000);
    double ax = xcSf64FromBits(ab);
    if (ax < 5.551115123125783e-17d) return xcSf64FromBits(b);
    if (ax > 19.1d) return xcSf64FromBits(sign | (u64)0x3FF0000000000000);
    if (ax < 9.5367431640625e-07d)
        {
        double c1 = 134217729.0 * ax;
        double hi2 = c1 - (c1 - ax);
        double lo3 = ax - hi2;
        double c4 = 134217729.0 * ax;
        double hi5 = c4 - (c4 - ax);
        double lo6 = ax - hi5;
        double p7 = ax * ax;
        double e8 = ((hi2 * hi5 - p7) + hi2 * lo6 + lo3 * hi5) + lo3 * lo6;
        e8 = e8 + (0.0d * ax + ax * 0.0d);
        double h9 = p7 + e8;
        double b11 = h9 - p7;
        double l10 = (p7 - (h9 - b11)) + (e8 - b11);
        double c12 = 134217729.0 * h9;
        double hi13 = c12 - (c12 - h9);
        double lo14 = h9 - hi13;
        double c15 = 134217729.0 * ax;
        double hi16 = c15 - (c15 - ax);
        double lo17 = ax - hi16;
        double p18 = h9 * ax;
        double e19 = ((hi13 * hi16 - p18) + hi13 * lo17 + lo14 * hi16) + lo14 * lo17;
        e19 = e19 + (l10 * ax + h9 * 0.0d);
        double h20 = p18 + e19;
        double b22 = h20 - p18;
        double l21 = (p18 - (h20 - b22)) + (e19 - b22);
        double c23 = 134217729.0 * h20;
        double hi24 = c23 - (c23 - h20);
        double lo25 = h20 - hi24;
        double c26 = 134217729.0 * -0.3333333333333333d;
        double hi27 = c26 - (c26 - -0.3333333333333333d);
        double lo28 = -0.3333333333333333d - hi27;
        double p29 = h20 * -0.3333333333333333d;
        double e30 = ((hi24 * hi27 - p29) + hi24 * lo28 + lo25 * hi27) + lo25 * lo28;
        e30 = e30 + (l21 * -0.3333333333333333d + h20 * -1.850371707708594e-17d);
        double h31 = p29 + e30;
        double b33 = h31 - p29;
        double l32 = (p29 - (h31 - b33)) + (e30 - b33);
        double s34 = ax + h31;
        double b36 = s34 - ax;
        double e35 = (ax - (s34 - b36)) + (h31 - b36);
        e35 = e35 + (0.0d + l32);
        double h37 = s34 + e35;
        double b39 = h37 - s34;
        double l38 = (s34 - (h37 - b39)) + (e35 - b39);
        double sres40 = xcSfDetRound64(h37, l38, (i32)0);
        return xcSf64FromBits(xcSf64Bits(sres40) | sign);
        }
    double y41 = -2.0d * ax;
    double t42 = y41 * 1.4426950408889634d;
    double kf43 = (t42 + 6755399441055744.0d) - 6755399441055744.0d;
    i32 k44 = (i32)kf43;
    double p45 = kf43 * 0.693147180559663d;
    double c49 = 134217729.0 * kf43;
    double hi50 = c49 - (c49 - kf43);
    double lo51 = kf43 - hi50;
    double p46 = kf43 * 2.8235290563031577e-13d;
    double e47 = ((hi50 * 2.8235290836183764e-13 - p46) + hi50 * -2.7315226803670282e-27 + lo51 * 2.8235290836183764e-13) + lo51 * -2.7315226803670282e-27;
    double p48 = kf43 * 1.94704509238075e-31d;
    double s52 = p45 + p46;
    double b53 = s52 - p45;
    double e54 = (p45 - (s52 - b53)) + (p46 - b53);
    e54 = e54 + e47;
    double kh55 = s52 + e54;
    double b57 = kh55 - s52;
    double kl56 = (s52 - (kh55 - b57)) + (e54 - b57);
    double s58 = kh55 + p48;
    double b60 = s58 - kh55;
    double e59 = (kh55 - (s58 - b60)) + (p48 - b60);
    e59 = e59 + (kl56 + 0.0d);
    double h61 = s58 + e59;
    double b63 = h61 - s58;
    double l62 = (s58 - (h61 - b63)) + (e59 - b63);
    double nh64 = -h61;
    double nl65 = -l62;
    double s66 = y41 + nh64;
    double b68 = s66 - y41;
    double e67 = (y41 - (s66 - b68)) + (nh64 - b68);
    e67 = e67 + (0.0d + nl65);
    double h69 = s66 + e67;
    double b71 = h69 - s66;
    double l70 = (s66 - (h69 - b71)) + (e67 - b71);
    double c72 = 134217729.0 * h69;
    double hi73 = c72 - (c72 - h69);
    double lo74 = h69 - hi73;
    double c75 = 134217729.0 * 7.659227034253205e-13d;
    double hi76 = c75 - (c75 - 7.659227034253205e-13d);
    double lo77 = 7.659227034253205e-13d - hi76;
    double p78 = 7.659227034253205e-13d * h69;
    double e79 = ((hi76 * hi73 - p78) + hi76 * lo74 + lo77 * hi73) + lo77 * lo74;
    e79 = e79 + (-1.721601735538788e-29d * h69 + 7.659227034253205e-13d * l70);
    double h80 = p78 + e79;
    double b82 = h80 - p78;
    double l81 = (p78 - (h80 - b82)) + (e79 - b82);
    double s83 = h80 + 1.1491255048655451e-11d;
    double b85 = s83 - h80;
    double e84 = (h80 - (s83 - b85)) + (1.1491255048655451e-11d - b85);
    e84 = e84 + (l81 + 7.461186003359502e-28d);
    double h86 = s83 + e84;
    double b88 = h86 - s83;
    double l87 = (s83 - (h86 - b88)) + (e84 - b88);
    double c89 = 134217729.0 * h86;
    double hi90 = c89 - (c89 - h86);
    double lo91 = h86 - hi90;
    double p92 = h86 * h69;
    double e93 = ((hi90 * hi73 - p92) + hi90 * lo74 + lo91 * hi73) + lo91 * lo74;
    e93 = e93 + (l87 * h69 + h86 * l70);
    double h94 = p92 + e93;
    double b96 = h94 - p92;
    double l95 = (p92 - (h94 - b96)) + (e93 - b96);
    double s97 = h94 + 1.605902351265174e-10d;
    double b99 = s97 - h94;
    double e98 = (h94 - (s97 - b99)) + (1.605902351265174e-10d - b99);
    e98 = e98 + (l95 + 4.151299205422718e-27d);
    double h100 = s97 + e98;
    double b102 = h100 - s97;
    double l101 = (s97 - (h100 - b102)) + (e98 - b102);
    double c103 = 134217729.0 * h100;
    double hi104 = c103 - (c103 - h100);
    double lo105 = h100 - hi104;
    double p106 = h100 * h69;
    double e107 = ((hi104 * hi73 - p106) + hi104 * lo74 + lo105 * hi73) + lo105 * lo74;
    e107 = e107 + (l101 * h69 + h100 * l70);
    double h108 = p106 + e107;
    double b110 = h108 - p106;
    double l109 = (p106 - (h108 - b110)) + (e107 - b110);
    double s111 = h108 + 2.087672243267577e-09d;
    double b113 = s111 - h108;
    double e112 = (h108 - (s111 - b113)) + (2.087672243267577e-09d - b113);
    e112 = e112 + (l109 + 1.0984520050351014e-25d);
    double h114 = s111 + e112;
    double b116 = h114 - s111;
    double l115 = (s111 - (h114 - b116)) + (e112 - b116);
    double c117 = 134217729.0 * h114;
    double hi118 = c117 - (c117 - h114);
    double lo119 = h114 - hi118;
    double p120 = h114 * h69;
    double e121 = ((hi118 * hi73 - p120) + hi118 * lo74 + lo119 * hi73) + lo119 * lo74;
    e121 = e121 + (l115 * h69 + h114 * l70);
    double h122 = p120 + e121;
    double b124 = h122 - p120;
    double l123 = (p120 - (h122 - b124)) + (e121 - b124);
    double s125 = h122 + 2.5052108402419037e-08d;
    double b127 = s125 - h122;
    double e126 = (h122 - (s125 - b127)) + (2.5052108402419037e-08d - b127);
    e126 = e126 + (l123 + 5.131061181027592e-25d);
    double h128 = s125 + e126;
    double b130 = h128 - s125;
    double l129 = (s125 - (h128 - b130)) + (e126 - b130);
    double c131 = 134217729.0 * h128;
    double hi132 = c131 - (c131 - h128);
    double lo133 = h128 - hi132;
    double p134 = h128 * h69;
    double e135 = ((hi132 * hi73 - p134) + hi132 * lo74 + lo133 * hi73) + lo133 * lo74;
    e135 = e135 + (l129 * h69 + h128 * l70);
    double h136 = p134 + e135;
    double b138 = h136 - p134;
    double l137 = (p134 - (h136 - b138)) + (e135 - b138);
    double s139 = h136 + 2.755731925285116e-07d;
    double b141 = s139 - h136;
    double e140 = (h136 - (s139 - b141)) + (2.755731925285116e-07d - b141);
    e140 = e140 + (l137 + 1.1022663529781528e-23d);
    double h142 = s139 + e140;
    double b144 = h142 - s139;
    double l143 = (s139 - (h142 - b144)) + (e140 - b144);
    double c145 = 134217729.0 * h142;
    double hi146 = c145 - (c145 - h142);
    double lo147 = h142 - hi146;
    double p148 = h142 * h69;
    double e149 = ((hi146 * hi73 - p148) + hi146 * lo74 + lo147 * hi73) + lo147 * lo74;
    e149 = e149 + (l143 * h69 + h142 * l70);
    double h150 = p148 + e149;
    double b152 = h150 - p148;
    double l151 = (p148 - (h150 - b152)) + (e149 - b152);
    double s153 = h150 + 2.7557319223978612e-06d;
    double b155 = s153 - h150;
    double e154 = (h150 - (s153 - b155)) + (2.7557319223978612e-06d - b155);
    e154 = e154 + (l151 + -1.11331694406557e-22d);
    double h156 = s153 + e154;
    double b158 = h156 - s153;
    double l157 = (s153 - (h156 - b158)) + (e154 - b158);
    double c159 = 134217729.0 * h156;
    double hi160 = c159 - (c159 - h156);
    double lo161 = h156 - hi160;
    double p162 = h156 * h69;
    double e163 = ((hi160 * hi73 - p162) + hi160 * lo74 + lo161 * hi73) + lo161 * lo74;
    e163 = e163 + (l157 * h69 + h156 * l70);
    double h164 = p162 + e163;
    double b166 = h164 - p162;
    double l165 = (p162 - (h164 - b166)) + (e163 - b166);
    double s167 = h164 + 2.4801587301574925e-05d;
    double b169 = s167 - h164;
    double e168 = (h164 - (s167 - b169)) + (2.4801587301574925e-05d - b169);
    e168 = e168 + (l165 + -2.6637473060685003e-23d);
    double h170 = s167 + e168;
    double b172 = h170 - s167;
    double l171 = (s167 - (h170 - b172)) + (e168 - b172);
    double c173 = 134217729.0 * h170;
    double hi174 = c173 - (c173 - h170);
    double lo175 = h170 - hi174;
    double p176 = h170 * h69;
    double e177 = ((hi174 * hi73 - p176) + hi174 * lo74 + lo175 * hi73) + lo175 * lo74;
    e177 = e177 + (l171 * h69 + h170 * l70);
    double h178 = p176 + e177;
    double b180 = h178 - p176;
    double l179 = (p176 - (h178 - b180)) + (e177 - b180);
    double s181 = h178 + 0.00019841269841269844d;
    double b183 = s181 - h178;
    double e182 = (h178 - (s181 - b183)) + (0.00019841269841269844d - b183);
    e182 = e182 + (l179 + -1.2070085469992182e-20d);
    double h184 = s181 + e182;
    double b186 = h184 - s181;
    double l185 = (s181 - (h184 - b186)) + (e182 - b186);
    double c187 = 134217729.0 * h184;
    double hi188 = c187 - (c187 - h184);
    double lo189 = h184 - hi188;
    double p190 = h184 * h69;
    double e191 = ((hi188 * hi73 - p190) + hi188 * lo74 + lo189 * hi73) + lo189 * lo74;
    e191 = e191 + (l185 * h69 + h184 * l70);
    double h192 = p190 + e191;
    double b194 = h192 - p190;
    double l193 = (p190 - (h192 - b194)) + (e191 - b194);
    double s195 = h192 + 0.0013888888888888892d;
    double b197 = s195 - h192;
    double e196 = (h192 - (s195 - b197)) + (0.0013888888888888892d - b197);
    e196 = e196 + (l193 + -1.7140428491319063e-20d);
    double h198 = s195 + e196;
    double b200 = h198 - s195;
    double l199 = (s195 - (h198 - b200)) + (e196 - b200);
    double c201 = 134217729.0 * h198;
    double hi202 = c201 - (c201 - h198);
    double lo203 = h198 - hi202;
    double p204 = h198 * h69;
    double e205 = ((hi202 * hi73 - p204) + hi202 * lo74 + lo203 * hi73) + lo203 * lo74;
    e205 = e205 + (l199 * h69 + h198 * l70);
    double h206 = p204 + e205;
    double b208 = h206 - p204;
    double l207 = (p204 - (h206 - b208)) + (e205 - b208);
    double s209 = h206 + 0.008333333333333333d;
    double b211 = s209 - h206;
    double e210 = (h206 - (s209 - b211)) + (0.008333333333333333d - b211);
    e210 = e210 + (l207 + 1.1553443572729682e-19d);
    double h212 = s209 + e210;
    double b214 = h212 - s209;
    double l213 = (s209 - (h212 - b214)) + (e210 - b214);
    double c215 = 134217729.0 * h212;
    double hi216 = c215 - (c215 - h212);
    double lo217 = h212 - hi216;
    double p218 = h212 * h69;
    double e219 = ((hi216 * hi73 - p218) + hi216 * lo74 + lo217 * hi73) + lo217 * lo74;
    e219 = e219 + (l213 * h69 + h212 * l70);
    double h220 = p218 + e219;
    double b222 = h220 - p218;
    double l221 = (p218 - (h220 - b222)) + (e219 - b222);
    double s223 = h220 + 0.041666666666666664d;
    double b225 = s223 - h220;
    double e224 = (h220 - (s223 - b225)) + (0.041666666666666664d - b225);
    e224 = e224 + (l221 + 2.311029818073028e-18d);
    double h226 = s223 + e224;
    double b228 = h226 - s223;
    double l227 = (s223 - (h226 - b228)) + (e224 - b228);
    double c229 = 134217729.0 * h226;
    double hi230 = c229 - (c229 - h226);
    double lo231 = h226 - hi230;
    double p232 = h226 * h69;
    double e233 = ((hi230 * hi73 - p232) + hi230 * lo74 + lo231 * hi73) + lo231 * lo74;
    e233 = e233 + (l227 * h69 + h226 * l70);
    double h234 = p232 + e233;
    double b236 = h234 - p232;
    double l235 = (p232 - (h234 - b236)) + (e233 - b236);
    double s237 = h234 + 0.16666666666666666d;
    double b239 = s237 - h234;
    double e238 = (h234 - (s237 - b239)) + (0.16666666666666666d - b239);
    e238 = e238 + (l235 + 9.251858680788497e-18d);
    double h240 = s237 + e238;
    double b242 = h240 - s237;
    double l241 = (s237 - (h240 - b242)) + (e238 - b242);
    double c243 = 134217729.0 * h240;
    double hi244 = c243 - (c243 - h240);
    double lo245 = h240 - hi244;
    double p246 = h240 * h69;
    double e247 = ((hi244 * hi73 - p246) + hi244 * lo74 + lo245 * hi73) + lo245 * lo74;
    e247 = e247 + (l241 * h69 + h240 * l70);
    double h248 = p246 + e247;
    double b250 = h248 - p246;
    double l249 = (p246 - (h248 - b250)) + (e247 - b250);
    double s251 = h248 + 0.5d;
    double b253 = s251 - h248;
    double e252 = (h248 - (s251 - b253)) + (0.5d - b253);
    e252 = e252 + (l249 + 2.4185305803166374e-24d);
    double h254 = s251 + e252;
    double b256 = h254 - s251;
    double l255 = (s251 - (h254 - b256)) + (e252 - b256);
    double c257 = 134217729.0 * h69;
    double hi258 = c257 - (c257 - h69);
    double lo259 = h69 - hi258;
    double c260 = 134217729.0 * h69;
    double hi261 = c260 - (c260 - h69);
    double lo262 = h69 - hi261;
    double p263 = h69 * h69;
    double e264 = ((hi258 * hi261 - p263) + hi258 * lo262 + lo259 * hi261) + lo259 * lo262;
    e264 = e264 + (l70 * h69 + h69 * l70);
    double h265 = p263 + e264;
    double b267 = h265 - p263;
    double l266 = (p263 - (h265 - b267)) + (e264 - b267);
    double c268 = 134217729.0 * h265;
    double hi269 = c268 - (c268 - h265);
    double lo270 = h265 - hi269;
    double c271 = 134217729.0 * h254;
    double hi272 = c271 - (c271 - h254);
    double lo273 = h254 - hi272;
    double p274 = h265 * h254;
    double e275 = ((hi269 * hi272 - p274) + hi269 * lo273 + lo270 * hi272) + lo270 * lo273;
    e275 = e275 + (l266 * h254 + h265 * l255);
    double h276 = p274 + e275;
    double b278 = h276 - p274;
    double l277 = (p274 - (h276 - b278)) + (e275 - b278);
    double s279 = h69 + h276;
    double b281 = s279 - h69;
    double e280 = (h69 - (s279 - b281)) + (h276 - b281);
    e280 = e280 + (l70 + l277);
    double h282 = s279 + e280;
    double b284 = h282 - s279;
    double l283 = (s279 - (h282 - b284)) + (e280 - b284);
    double s289 = 1.0d + h69;
    double b291 = s289 - 1.0d;
    double e290 = (1.0d - (s289 - b291)) + (h69 - b291);
    e290 = e290 + (0.0d + l70);
    double h292 = s289 + e290;
    double b294 = h292 - s289;
    double l293 = (s289 - (h292 - b294)) + (e290 - b294);
    double s295 = h292 + h276;
    double b297 = s295 - h292;
    double e296 = (h292 - (s295 - b297)) + (h276 - b297);
    e296 = e296 + (l293 + l277);
    double h298 = s295 + e296;
    double b300 = h298 - s295;
    double l299 = (s295 - (h298 - b300)) + (e296 - b300);
    double nh285 = 0.0d;
    double nl286 = 0.0d;
    double dh287 = 0.0d;
    double dl288 = 0.0d;
    if (k44 == (i32)0)
        {
        nh285 = -h282;
        nl286 = -l283;
    double s301 = 2.0d + h282;
    double b303 = s301 - 2.0d;
    double e302 = (2.0d - (s301 - b303)) + (h282 - b303);
    e302 = e302 + (0.0d + l283);
    double h304 = s301 + e302;
    double b306 = h304 - s301;
    double l305 = (s301 - (h304 - b306)) + (e302 - b306);
        dh287 = h304;
        dl288 = l305;
        }
    else
        {
        double sc307 = xcSf64FromBits((u64)(k44 + (i32)1023) << (u64)52);
    double h308 = h298 * sc307;
    double l309 = l299 * sc307;
        double nh310 = -h308;
        double nl311 = -l309;
        double s312 = 1.0d + nh310;
        double b314 = s312 - 1.0d;
        double e313 = (1.0d - (s312 - b314)) + (nh310 - b314);
        e313 = e313 + (0.0d + nl311);
        double h315 = s312 + e313;
        double b317 = h315 - s312;
        double l316 = (s312 - (h315 - b317)) + (e313 - b317);
        nh285 = h315;
        nl286 = l316;
    double s318 = 1.0d + h308;
    double b320 = s318 - 1.0d;
    double e319 = (1.0d - (s318 - b320)) + (h308 - b320);
    e319 = e319 + (0.0d + l309);
    double h321 = s318 + e319;
    double b323 = h321 - s318;
    double l322 = (s318 - (h321 - b323)) + (e319 - b323);
        dh287 = h321;
        dl288 = l322;
        }
    double q324 = nh285 / dh287;
    double c325 = 134217729.0 * dh287;
    double hi326 = c325 - (c325 - dh287);
    double lo327 = dh287 - hi326;
    double c328 = 134217729.0 * q324;
    double hi329 = c328 - (c328 - q324);
    double lo330 = q324 - hi329;
    double p331 = dh287 * q324;
    double e332 = ((hi326 * hi329 - p331) + hi326 * lo330 + lo327 * hi329) + lo327 * lo330;
    e332 = e332 + (dl288 * q324 + dh287 * 0.0d);
    double h333 = p331 + e332;
    double b335 = h333 - p331;
    double l334 = (p331 - (h333 - b335)) + (e332 - b335);
    double nh336 = -h333;
    double nl337 = -l334;
    double s338 = nh285 + nh336;
    double b340 = s338 - nh285;
    double e339 = (nh285 - (s338 - b340)) + (nh336 - b340);
    e339 = e339 + (nl286 + nl337);
    double h341 = s338 + e339;
    double b343 = h341 - s338;
    double l342 = (s338 - (h341 - b343)) + (e339 - b343);
    double q344 = h341 / dh287;
    double q345 = l342 / dh287;
    double s346 = q324 + q344;
    double b348 = s346 - q324;
    double e347 = (q324 - (s346 - b348)) + (q344 - b348);
    e347 = e347 + (0.0d + 0.0d);
    double h349 = s346 + e347;
    double b351 = h349 - s346;
    double l350 = (s346 - (h349 - b351)) + (e347 - b351);
    double s352 = h349 + q345;
    double b354 = s352 - h349;
    double e353 = (h349 - (s352 - b354)) + (q345 - b354);
    e353 = e353 + (l350 + 0.0d);
    double h355 = s352 + e353;
    double b357 = h355 - s352;
    double l356 = (s352 - (h355 - b357)) + (e353 - b357);
    double res358 = xcSfDetRound64(h355, l356, (i32)0);
    return xcSf64FromBits(xcSf64Bits(res358) | sign);
    }
double xcFdetPow64(double x, double y)
    {
    u64 xb = xcSf64Bits(x);
    u64 yb = xcSf64Bits(y);
    u64 xabs = xb & (u64)0x7FFFFFFFFFFFFFFF;
    u64 yabs = yb & (u64)0x7FFFFFFFFFFFFFFF;
    if (yabs > (u64)0x7FF0000000000000) { if (xb == (u64)0x3FF0000000000000) return 1.0d; return xcSf64FromBits((u64)0x7FF8000000000000); }
    if (xabs > (u64)0x7FF0000000000000) { if (yabs == (u64)0) return 1.0d; return xcSf64FromBits((u64)0x7FF8000000000000); }
    if (yabs == (u64)0) return 1.0d;
    if (xb == (u64)0x3FF0000000000000) return 1.0d;
    if (yb == (u64)0x3FF0000000000000) return x;
    if (yb == (u64)0xBFF0000000000000) return 1.0d / x;
    if (yb == (u64)0x7FF0000000000000)
        {
        if (xabs == (u64)0x3FF0000000000000) return 1.0d;
        if (xabs > (u64)0x3FF0000000000000) return xcSf64FromBits((u64)0x7FF0000000000000);
        return 0.0d;
        }
    if (yb == (u64)0xFFF0000000000000)
        {
        if (xabs == (u64)0x3FF0000000000000) return 1.0d;
        if (xabs > (u64)0x3FF0000000000000) return 0.0d;
        return xcSf64FromBits((u64)0x7FF0000000000000);
        }
    i32 pk = xcSfDetF64Parity(y);
    if (xabs == (u64)0)
        {
        bool neg = (xb & (u64)0x8000000000000000) != (u64)0;
        if (y < 0.0d) return xcSf64FromBits((pk == (i32)2 && neg) ? (u64)0xFFF0000000000000 : (u64)0x7FF0000000000000);
        return xcSf64FromBits((pk == (i32)2 && neg) ? (u64)0x8000000000000000 : (u64)0);
        }
    if (xabs == (u64)0x7FF0000000000000)
        {
        bool neg = (xb & (u64)0x8000000000000000) != (u64)0;
        if (y > 0.0d) return xcSf64FromBits((pk == (i32)2 && neg) ? (u64)0xFFF0000000000000 : (u64)0x7FF0000000000000);
        return xcSf64FromBits((pk == (i32)2 && neg) ? (u64)0x8000000000000000 : (u64)0);
        }
    bool negRes = false;
    double ax = xcSf64FromBits(xabs);
    if ((xb & (u64)0x8000000000000000) != (u64)0)
        {
        if (pk == (i32)0) return xcSf64FromBits((u64)0x7FF8000000000000);
        negRes = pk == (i32)2;
        }
    if (yabs < (u64)0x3BD0000000000000) return negRes ? -1.0d : 1.0d;
    if (ax == 1.0d) return negRes ? -1.0d : 1.0d;
    i32 ye = (i32)((yb >> (u64)52) & (u64)0x7FF) - (i32)1023;
    double ym = xcSf64FromBits((u64)0x3FF0000000000000 | (yb & (u64)0xFFFFFFFFFFFFF));
    u64 b1 = xcSf64Bits(ax);
    u64 ex = b1 >> (u64)52;
    i32 k;
    u64 mant;
    if (ex != (u64)0)
        {
        k = (i32)ex - (i32)1023;
        mant = (b1 & (u64)0xFFFFFFFFFFFFF) | (u64)0x10000000000000;
        }
    else
        {
        u64 t = b1 & (u64)0xFFFFFFFFFFFFF;
        i32 sh = (i32)0;
        while ((t & (u64)0x10000000000000) == (u64)0)
            {
            t = t << (u64)1;
            sh = sh + (i32)1;
            }
        mant = t;
        k = (i32)0 - (i32)1022 - sh;
        }
    double m = 0.0d;
    if (mant >= (u64)6369051672525773)
        {
        m = (double)mant * 1.1102230246251565e-16d;
        k = k + (i32)1;
        }
    else
        m = (double)mant * 2.220446049250313e-16d;
    double a2 = m - 1.0d;
    double dh3 = m + 1.0d;
    double b5 = dh3 - m;
    double dl4 = (m - (dh3 - b5)) + (1.0d - b5);
    double q6 = a2 / dh3;
    double c7 = 134217729.0 * dh3;
    double hi8 = c7 - (c7 - dh3);
    double lo9 = dh3 - hi8;
    double c10 = 134217729.0 * q6;
    double hi11 = c10 - (c10 - q6);
    double lo12 = q6 - hi11;
    double p13 = dh3 * q6;
    double e14 = ((hi8 * hi11 - p13) + hi8 * lo12 + lo9 * hi11) + lo9 * lo12;
    e14 = e14 + (dl4 * q6 + dh3 * 0.0d);
    double h15 = p13 + e14;
    double b17 = h15 - p13;
    double l16 = (p13 - (h15 - b17)) + (e14 - b17);
    double nh18 = -h15;
    double nl19 = -l16;
    double s20 = a2 + nh18;
    double b22 = s20 - a2;
    double e21 = (a2 - (s20 - b22)) + (nh18 - b22);
    e21 = e21 + (0.0d + nl19);
    double h23 = s20 + e21;
    double b25 = h23 - s20;
    double l24 = (s20 - (h23 - b25)) + (e21 - b25);
    double q26 = h23 / dh3;
    double q27 = l24 / dh3;
    double s28 = q6 + q26;
    double b30 = s28 - q6;
    double e29 = (q6 - (s28 - b30)) + (q26 - b30);
    e29 = e29 + (0.0d + 0.0d);
    double h31 = s28 + e29;
    double b33 = h31 - s28;
    double l32 = (s28 - (h31 - b33)) + (e29 - b33);
    double s34 = h31 + q27;
    double b36 = s34 - h31;
    double e35 = (h31 - (s34 - b36)) + (q27 - b36);
    e35 = e35 + (l32 + 0.0d);
    double h37 = s34 + e35;
    double b39 = h37 - s34;
    double l38 = (s34 - (h37 - b39)) + (e35 - b39);
    double c40 = 134217729.0 * h37;
    double hi41 = c40 - (c40 - h37);
    double lo42 = h37 - hi41;
    double c43 = 134217729.0 * h37;
    double hi44 = c43 - (c43 - h37);
    double lo45 = h37 - hi44;
    double p46 = h37 * h37;
    double e47 = ((hi41 * hi44 - p46) + hi41 * lo45 + lo42 * hi44) + lo42 * lo45;
    e47 = e47 + (l38 * h37 + h37 * l38);
    double h48 = p46 + e47;
    double b50 = h48 - p46;
    double l49 = (p46 - (h48 - b50)) + (e47 - b50);
    double c51 = 134217729.0 * h48;
    double hi52 = c51 - (c51 - h48);
    double lo53 = h48 - hi52;
    double c54 = 134217729.0 * 0.060216411378146276d;
    double hi55 = c54 - (c54 - 0.060216411378146276d);
    double lo56 = 0.060216411378146276d - hi55;
    double p57 = 0.060216411378146276d * h48;
    double e58 = ((hi55 * hi52 - p57) + hi55 * lo53 + lo56 * hi52) + lo56 * lo53;
    e58 = e58 + (-1.5018839289852262e-18d * h48 + 0.060216411378146276d * l49);
    double h59 = p57 + e58;
    double b61 = h59 - p57;
    double l60 = (p57 - (h59 - b61)) + (e58 - b61);
    double s62 = h59 + 0.05833679373233565d;
    double b64 = s62 - h59;
    double e63 = (h59 - (s62 - b64)) + (0.05833679373233565d - b64);
    e63 = e63 + (l60 + 3.0985361814287324e-18d);
    double h65 = s62 + e63;
    double b67 = h65 - s62;
    double l66 = (s62 - (h65 - b67)) + (e63 - b67);
    double c68 = 134217729.0 * h65;
    double hi69 = c68 - (c68 - h65);
    double lo70 = h65 - hi69;
    double p71 = h65 * h48;
    double e72 = ((hi69 * hi52 - p71) + hi69 * lo53 + lo70 * hi52) + lo70 * lo53;
    e72 = e72 + (l66 * h48 + h65 * l49);
    double h73 = p71 + e72;
    double b75 = h73 - p71;
    double l74 = (p71 - (h73 - b75)) + (e72 - b75);
    double s76 = h73 + 0.06668373640944054d;
    double b78 = s76 - h73;
    double e77 = (h73 - (s76 - b78)) + (0.06668373640944054d - b78);
    e77 = e77 + (l74 + -5.722516613108046e-18d);
    double h79 = s76 + e77;
    double b81 = h79 - s76;
    double l80 = (s76 - (h79 - b81)) + (e77 - b81);
    double c82 = 134217729.0 * h79;
    double hi83 = c82 - (c82 - h79);
    double lo84 = h79 - hi83;
    double p85 = h79 * h48;
    double e86 = ((hi83 * hi52 - p85) + hi83 * lo53 + lo84 * hi52) + lo84 * lo53;
    e86 = e86 + (l80 * h48 + h79 * l49);
    double h87 = p85 + e86;
    double b89 = h87 - p85;
    double l88 = (p85 - (h87 - b89)) + (e86 - b89);
    double s90 = h87 + 0.07692271704746934d;
    double b92 = s90 - h87;
    double e91 = (h87 - (s90 - b92)) + (0.07692271704746934d - b92);
    e91 = e91 + (l88 + -4.6716113271148645e-18d);
    double h93 = s90 + e91;
    double b95 = h93 - s90;
    double l94 = (s90 - (h93 - b95)) + (e91 - b95);
    double c96 = 134217729.0 * h93;
    double hi97 = c96 - (c96 - h93);
    double lo98 = h93 - hi97;
    double p99 = h93 * h48;
    double e100 = ((hi97 * hi52 - p99) + hi97 * lo53 + lo98 * hi52) + lo98 * lo53;
    e100 = e100 + (l94 * h48 + h93 * l49);
    double h101 = p99 + e100;
    double b103 = h101 - p99;
    double l102 = (p99 - (h101 - b103)) + (e100 - b103);
    double s104 = h101 + 0.09090909559239412d;
    double b106 = s104 - h101;
    double e105 = (h101 - (s104 - b106)) + (0.09090909559239412d - b106);
    e105 = e105 + (l102 + 1.86028872847512e-18d);
    double h107 = s104 + e105;
    double b109 = h107 - s104;
    double l108 = (s104 - (h107 - b109)) + (e105 - b109);
    double c110 = 134217729.0 * h107;
    double hi111 = c110 - (c110 - h107);
    double lo112 = h107 - hi111;
    double p113 = h107 * h48;
    double e114 = ((hi111 * hi52 - p113) + hi111 * lo53 + lo112 * hi52) + lo112 * lo53;
    e114 = e114 + (l108 * h48 + h107 * l49);
    double h115 = p113 + e114;
    double b117 = h115 - p113;
    double l116 = (p113 - (h115 - b117)) + (e114 - b117);
    double s118 = h115 + 0.11111111107406635d;
    double b120 = s118 - h115;
    double e119 = (h115 - (s118 - b120)) + (0.11111111107406635d - b120);
    e119 = e119 + (l116 + -1.2266064554514597e-18d);
    double h121 = s118 + e119;
    double b123 = h121 - s118;
    double l122 = (s118 - (h121 - b123)) + (e119 - b123);
    double c124 = 134217729.0 * h121;
    double hi125 = c124 - (c124 - h121);
    double lo126 = h121 - hi125;
    double p127 = h121 * h48;
    double e128 = ((hi125 * hi52 - p127) + hi125 * lo53 + lo126 * hi52) + lo126 * lo53;
    e128 = e128 + (l122 * h48 + h121 * l49);
    double h129 = p127 + e128;
    double b131 = h129 - p127;
    double l130 = (p127 - (h129 - b131)) + (e128 - b131);
    double s132 = h129 + 0.142857142857311d;
    double b134 = s132 - h129;
    double e133 = (h129 - (s132 - b134)) + (0.142857142857311d - b134);
    e133 = e133 + (l130 + -7.854933071042028e-18d);
    double h135 = s132 + e133;
    double b137 = h135 - s132;
    double l136 = (s132 - (h135 - b137)) + (e133 - b137);
    double c138 = 134217729.0 * h135;
    double hi139 = c138 - (c138 - h135);
    double lo140 = h135 - hi139;
    double p141 = h135 * h48;
    double e142 = ((hi139 * hi52 - p141) + hi139 * lo53 + lo140 * hi52) + lo140 * lo53;
    e142 = e142 + (l136 * h48 + h135 * l49);
    double h143 = p141 + e142;
    double b145 = h143 - p141;
    double l144 = (p141 - (h143 - b145)) + (e142 - b145);
    double s146 = h143 + 0.19999999999999962d;
    double b148 = s146 - h143;
    double e147 = (h143 - (s146 - b148)) + (0.19999999999999962d - b148);
    e147 = e147 + (l144 + -9.71798612019343e-18d);
    double h149 = s146 + e147;
    double b151 = h149 - s146;
    double l150 = (s146 - (h149 - b151)) + (e147 - b151);
    double c152 = 134217729.0 * h149;
    double hi153 = c152 - (c152 - h149);
    double lo154 = h149 - hi153;
    double p155 = h149 * h48;
    double e156 = ((hi153 * hi52 - p155) + hi153 * lo53 + lo154 * hi52) + lo154 * lo53;
    e156 = e156 + (l150 * h48 + h149 * l49);
    double h157 = p155 + e156;
    double b159 = h157 - p155;
    double l158 = (p155 - (h157 - b159)) + (e156 - b159);
    double s160 = h157 + 0.3333333333333333d;
    double b162 = s160 - h157;
    double e161 = (h157 - (s160 - b162)) + (0.3333333333333333d - b162);
    e161 = e161 + (l158 + 1.8849378521291346e-17d);
    double h163 = s160 + e161;
    double b165 = h163 - s160;
    double l164 = (s160 - (h163 - b165)) + (e161 - b165);
    double c166 = 134217729.0 * h163;
    double hi167 = c166 - (c166 - h163);
    double lo168 = h163 - hi167;
    double p169 = h163 * h48;
    double e170 = ((hi167 * hi52 - p169) + hi167 * lo53 + lo168 * hi52) + lo168 * lo53;
    e170 = e170 + (l164 * h48 + h163 * l49);
    double h171 = p169 + e170;
    double b173 = h171 - p169;
    double l172 = (p169 - (h171 - b173)) + (e170 - b173);
    double s174 = h171 + 1.0d;
    double b176 = s174 - h171;
    double e175 = (h171 - (s174 - b176)) + (1.0d - b176);
    e175 = e175 + (l172 + -5.08885485752566e-23d);
    double h177 = s174 + e175;
    double b179 = h177 - s174;
    double l178 = (s174 - (h177 - b179)) + (e175 - b179);
    double h180 = h177 * 2.0d;
    double l181 = l178 * 2.0d;
    double c182 = 134217729.0 * h37;
    double hi183 = c182 - (c182 - h37);
    double lo184 = h37 - hi183;
    double c185 = 134217729.0 * h180;
    double hi186 = c185 - (c185 - h180);
    double lo187 = h180 - hi186;
    double p188 = h37 * h180;
    double e189 = ((hi183 * hi186 - p188) + hi183 * lo187 + lo184 * hi186) + lo184 * lo187;
    e189 = e189 + (l38 * h180 + h37 * l181);
    double h190 = p188 + e189;
    double b192 = h190 - p188;
    double l191 = (p188 - (h190 - b192)) + (e189 - b192);
    double kf193 = (double)k;
    double p194 = kf193 * 0.693147180559663d;
    double c198 = 134217729.0 * kf193;
    double hi199 = c198 - (c198 - kf193);
    double lo200 = kf193 - hi199;
    double p195 = kf193 * 2.8235290563031577e-13d;
    double e196 = ((hi199 * 2.8235290836183764e-13 - p195) + hi199 * -2.7315226803670282e-27 + lo200 * 2.8235290836183764e-13) + lo200 * -2.7315226803670282e-27;
    double p197 = kf193 * 1.94704509238075e-31d;
    double s201 = p194 + p195;
    double b202 = s201 - p194;
    double e203 = (p194 - (s201 - b202)) + (p195 - b202);
    e203 = e203 + e196;
    double kh204 = s201 + e203;
    double b206 = kh204 - s201;
    double kl205 = (s201 - (kh204 - b206)) + (e203 - b206);
    double s207 = kh204 + p197;
    double b209 = s207 - kh204;
    double e208 = (kh204 - (s207 - b209)) + (p197 - b209);
    e208 = e208 + (kl205 + 0.0d);
    double h210 = s207 + e208;
    double b212 = h210 - s207;
    double l211 = (s207 - (h210 - b212)) + (e208 - b212);
    double s213 = h190 + h210;
    double b215 = s213 - h190;
    double e214 = (h190 - (s213 - b215)) + (h210 - b215);
    e214 = e214 + (l191 + l211);
    double h216 = s213 + e214;
    double b218 = h216 - s213;
    double l217 = (s213 - (h216 - b218)) + (e214 - b218);
    double c219 = 134217729.0 * h216;
    double hi220 = c219 - (c219 - h216);
    double lo221 = h216 - hi220;
    double c222 = 134217729.0 * ym;
    double hi223 = c222 - (c222 - ym);
    double lo224 = ym - hi223;
    double p225 = h216 * ym;
    double e226 = ((hi220 * hi223 - p225) + hi220 * lo224 + lo221 * hi223) + lo221 * lo224;
    e226 = e226 + (l217 * ym + h216 * 0.0d);
    double h227 = p225 + e226;
    double b229 = h227 - p225;
    double l228 = (p225 - (h227 - b229)) + (e226 - b229);
    if (y < 0.0d)
        {
        h227 = -h227;
        l228 = -l228;
        }
    if (ye >= (i32)63)
        {
        if (h227 > 0.0d) return xcSf64FromBits(negRes ? (u64)0xFFF0000000000000 : (u64)0x7FF0000000000000);
        return xcSf64FromBits(negRes ? (u64)0x8000000000000000 : (u64)0);
        }
    if (ye <= (i32)-91) return 1.0d;
    double sc230 = xcSf64FromBits((u64)(ye + (i32)1023) << (u64)52);
    double xh = h227 * sc230;
    double xl = l228 * sc230;
    double res = xcFdetExpX64(xh, xl);
    if (negRes) res = xcSf64FromBits(xcSf64Bits(res) | (u64)0x8000000000000000);
    return res;
    }