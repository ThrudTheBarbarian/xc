// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.
//
// The field arithmetic, point formulas and scalar multiplications below
// follow BearSSL's ec_p256_m31 (src/ec/ec_p256_m31.c, commit
// a8f933a27b14eaf3a348fe9b294bf4262dbb216c):
//   Copyright (c) 2017 Thomas Pornin
//   Permission is hereby granted, free of charge, to any person obtaining a
//   copy of this software and associated documentation files (the
//   "Software"), to deal in the Software without restriction, including
//   without limitation the rights to use, copy, modify, merge, publish,
//   distribute, sublicense, and/or sell copies of the Software, and to permit
//   persons to whom the Software is furnished to do so, subject to the
//   following conditions: The above copyright notice and this permission
//   notice shall be included in all copies or substantial portions of the
//   Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.

// P256.xc — Diffie-Hellman on the NIST P-256 curve (secp256r1; FIPS 186-5,
// SP 800-56A), in constant time.
//
//     P256PrivateKey* mine = P256PrivateKey.generate();
//     Data* pub = mine.publicKey().x963();                  // send these 65 bytes
//     P256PublicKey* peer = P256PublicKey.withX963(theirs); // null if not on the curve
//     secret: Data* shared = mine.sharedSecret(peer);       // the 32-byte X coordinate
//
// A field element is nine 30-bit limbs in u32s, little-endian, kept below
// twice the modulus; products are summed in u64s and reduced with signed
// carries. Points are in Jacobian coordinates, 27 limbs: x, y, then z, with
// z = 0 for the point at infinity. Multiplying a point by a scalar takes
// two bits at a time against a window of P, 2P and 3P; multiplying the
// generator takes four bits at a time from a table of 1G to 15G. Window
// entries are picked with masks, by reading every entry, and the "still at
// infinity" flag is a mask too, so nothing branches on or indexes by a
// scalar bit. Secret temporaries are wiped on return.
//
// generate() returns null if the system's random source fails.
#import "Foundation.xc"
#import "Memory.xc"
#import "SecureRandom.xc"

// The modulus p = 2^256 - 2^224 + 2^192 + 2^96 - 1, in 30-bit limbs.
u32 _p256P[9] = { 0x3FFFFFFF, 0x3FFFFFFF, 0x3FFFFFFF, 0x0000003F, 0x00000000,
                  0x00000000, 0x00001000, 0x3FFFC000, 0x0000FFFF };

// The curve's b coefficient (y^2 = x^3 - 3x + b), in 30-bit limbs.
u32 _p256B[9] = { 0x27D2604B, 0x2F38F0F8, 0x053B0F63, 0x0741AC33, 0x1886BC65,
                  0x2EF555DA, 0x293E7B3E, 0x0D762A8E, 0x00005AC6 };

// The group order n, big-endian.
u8 _p256N[32] = { 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF,
                  0xFF, 0xFF, 0xFF, 0xFF, 0xBC, 0xE6, 0xFA, 0xAD, 0xA7, 0x17, 0x9E, 0x84,
                  0xF3, 0xB9, 0xCA, 0xC2, 0xFC, 0x63, 0x25, 0x51 };

// kG for k = 1 to 15, affine: 18 limbs each, x then y.
u32 _p256G[270] = {
    // 1G: x, then y
    0x1898C296, 0x1284E517, 0x1EB33A0F, 0x00DF604B, 0x2440F277, 0x339B958E,
    0x04247F8B, 0x347CB84B, 0x00006B17, 0x37BF51F5, 0x2ED901A0, 0x3315ECEC,
    0x338CD5DA, 0x0F9E162B, 0x1FAD29F0, 0x27F9B8EE, 0x10B8BF86, 0x00004FE3,
    // 2G: x, then y
    0x07669978, 0x182D23F1, 0x3F21B35A, 0x225A789D, 0x351AC3C0, 0x08E00C12,
    0x34F7E8A5, 0x1EC62340, 0x00007CF2, 0x227873D1, 0x3812DE74, 0x0E982299,
    0x1F6B798F, 0x3430DBBA, 0x366B1A7D, 0x2D040293, 0x154436E3, 0x00000777,
    // 3G: x, then y
    0x06E7FD6C, 0x2D05986F, 0x3ADA985F, 0x31ADC87B, 0x0BF165E6, 0x1FBE5475,
    0x30A44C8F, 0x3934698C, 0x00005ECB, 0x227D5032, 0x29E6C49E, 0x04FB83D9,
    0x0AAC0D8E, 0x24A2ECD8, 0x2C1B3869, 0x0FF7E374, 0x19031266, 0x00008734,
    // 4G: x, then y
    0x2B030852, 0x024C0911, 0x05596EF5, 0x07F8B6DE, 0x262BD003, 0x3779967B,
    0x08FBBA02, 0x128D4CB4, 0x0000E253, 0x184ED8C6, 0x310B08FC, 0x30EE0055,
    0x3F25B0FC, 0x062D764E, 0x3FB97F6A, 0x33CC719D, 0x15D69318, 0x0000E0F1,
    // 5G: x, then y
    0x03D033ED, 0x05552837, 0x35BE5242, 0x2320BF47, 0x268FDFEF, 0x13215821,
    0x140D2D78, 0x02DE9454, 0x00005159, 0x3DA16DA4, 0x0742ED13, 0x0D80888D,
    0x004BC035, 0x0A79260D, 0x06FCDAFE, 0x2727D8AE, 0x1F6A2412, 0x0000E0C1,
    // 6G: x, then y
    0x3C2291A9, 0x1AC2ABA4, 0x3B215B4C, 0x131D037A, 0x17DDE302, 0x0C90B2E2,
    0x0602C92D, 0x05CA9DA9, 0x0000B01A, 0x0FC77FE2, 0x35F1214E, 0x07E16BDF,
    0x003DDC07, 0x2703791C, 0x3038B7EE, 0x3DAD56FE, 0x041D0C8D, 0x0000E85C,
    // 7G: x, then y
    0x3187B2A3, 0x0018A1C0, 0x00FEF5B3, 0x3E7E2E2A, 0x01FB607E, 0x2CC199F0,
    0x37B4625B, 0x0EDBE82F, 0x00008E53, 0x01F400B4, 0x15786A1B, 0x3041B21C,
    0x31CD8CF2, 0x35900053, 0x1A7E0E9B, 0x318366D0, 0x076F780C, 0x000073EB,
    // 8G: x, then y
    0x1B6FB393, 0x13767707, 0x3CE97DBB, 0x348E2603, 0x354CADC1, 0x09D0B4EA,
    0x1B053404, 0x1DE76FBA, 0x000062D9, 0x0F09957E, 0x295029A8, 0x3E76A78D,
    0x3B547DAE, 0x27CEE0A2, 0x0575DC45, 0x1D8244FF, 0x332F647A, 0x0000AD5A,
    // 9G: x, then y
    0x10949EE0, 0x1E7A292E, 0x06DF8B3D, 0x02B2E30B, 0x31F8729E, 0x24E35475,
    0x30B71878, 0x35EDBFB7, 0x0000EA68, 0x0DD048FA, 0x21688929, 0x0DE823FE,
    0x1C53FAA9, 0x0EA0C84D, 0x052A592A, 0x1FCE7870, 0x11325CB2, 0x00002A27,
    // 10G: x, then y
    0x04C5723F, 0x30D81A50, 0x048306E4, 0x329B11C7, 0x223FB545, 0x085347A8,
    0x2993E591, 0x1B5ACA8E, 0x0000CEF6, 0x04AF0773, 0x28D2EEA9, 0x2751EEEC,
    0x037B4A7F, 0x3B4C1059, 0x08F37674, 0x2AE906E1, 0x18A88A6A, 0x00008786,
    // 11G: x, then y
    0x34BC21D1, 0x0CCE474D, 0x15048BF4, 0x1D0BB409, 0x021CDA16, 0x20DE76C3,
    0x34C59063, 0x04EDE20E, 0x00003ED1, 0x282A3740, 0x0BE3BBF3, 0x29889DAE,
    0x03413697, 0x34C68A09, 0x210EBE93, 0x0C8A224C, 0x0826B331, 0x00009099,
    // 12G: x, then y
    0x0624E3C4, 0x140317BA, 0x2F82C99D, 0x260C0A2C, 0x25D55179, 0x194DCC83,
    0x3D95E462, 0x356F6A05, 0x0000741D, 0x0D4481D3, 0x2657FC8B, 0x1BA5CA71,
    0x3AE44B0D, 0x07B1548E, 0x0E0D5522, 0x05FDC567, 0x2D1AA70E, 0x00000770,
    // 13G: x, then y
    0x06072C01, 0x23857675, 0x1EAD58A9, 0x0B8A12D9, 0x1EE2FC79, 0x0177CB61,
    0x0495A618, 0x20DEB82B, 0x0000177C, 0x2FC7BFD8, 0x310EEF8B, 0x1FB4DF39,
    0x3B8530E8, 0x0F4E7226, 0x0246B6D0, 0x2A558A24, 0x163353AF, 0x000063BB,
    // 14G: x, then y
    0x24D2920B, 0x1C249DCC, 0x2069C5E5, 0x09AB2F9E, 0x36DF3CF1, 0x1991FD0C,
    0x062B97A7, 0x1E80070E, 0x000054E7, 0x20D0B375, 0x2E9F20BD, 0x35090081,
    0x1C7A9DDC, 0x22E7C371, 0x087E3016, 0x03175421, 0x3C6ECA7D, 0x0000F599,
    // 15G: x, then y
    0x259B9D5F, 0x0D9A318F, 0x23A0EF16, 0x00EBE4B7, 0x088265AE, 0x2CDE2666,
    0x2BAE7ADF, 0x1371A5C6, 0x0000F045, 0x0D034F36, 0x1F967378, 0x1B5FA3F4,
    0x0EC8739D, 0x1643E62A, 0x1653947E, 0x22D1F4E6, 0x0FB8D64B, 0x0000B5B9
    };

class P256
    {
    // 1 when x == y, else 0, without a branch.
    static secret: u32 _eq(secret: u32 x, secret: u32 y) : constantTime
        {
        secret: u32 q = x ^ y;
        return ((q | (0 - q)) >> 31) ^ 1;
        }

    // d = s when ctl is 1, unchanged when it is 0 (n limbs).
    static void _ccopy(secret: u32 ctl, secret: u32* d, secret: u32* s, u32 n) : constantTime
        {
        secret: u32 m = 0 - ctl;
        for (u32 i = 0; i < n; i++)
            d[i] = d[i] ^ (m & (d[i] ^ s[i]));
        }

    static void _copy(secret: u32* d, secret: u32* s, u32 n) : constantTime
        {
        for (u32 i = 0; i < n; i++)
            d[i] = s[i];
        }

    // 32 big-endian bytes to nine 30-bit limbs.
    static void _decode(secret: u32* d, secret: u8* src) : constantTime
        {
        secret: u32 acc = 0;
        u32 accLen = 0;
        u32 at = 0;
        for (i32 i = 31; i >= 0; i--)
            {
            secret: u32 b = (u32)src[i];
            if (accLen < 22)
                {
                acc = acc | (b << accLen);
                accLen = accLen + 8;
                }
            else
                {
                d[at] = (acc | (b << accLen)) & 0x3FFFFFFF;
                at = at + 1;
                acc = b >> (30 - accLen);
                accLen = accLen - 22;
                }
            }
        d[8] = acc;
        }

    // Nine 30-bit limbs (below p) to 32 big-endian bytes.
    static void _encode(secret: u8* dst, secret: u32* src) : constantTime
        {
        secret: u32 acc = 0;
        u32 accLen = 0;
        u32 at = 0;
        for (i32 i = 31; i >= 0; i--)
            {
            if (accLen < 8)
                {
                secret: u32 w = src[at];
                at = at + 1;
                dst[i] = (u8)(acc | (w << accLen));
                acc = w >> (8 - accLen);
                accLen = accLen + 22;
                }
            else
                {
                dst[i] = (u8)acc;
                acc = acc >> 8;
                accLen = accLen - 8;
                }
            }
        }

    // d = a + b mod p. Inputs fit on 257 bits; the result is below 2p.
    static void _add(secret: u32* d, secret: u32* a, secret: u32* b) : constantTime
        {
        secret: u32 w = 0;
        secret: u32 cc = 0;
        for (u32 i = 0; i < 9; i++)
            {
            w = a[i] + b[i] + cc;
            d[i] = w & 0x3FFFFFFF;
            cc = w >> 30;
            }
        w = w >> 16;
        d[8] = d[8] & 0xFFFF;
        d[3] = d[3] - (w << 6);
        d[6] = d[6] - (w << 12);
        d[7] = d[7] + (w << 14);
        cc = w;
        for (u32 i = 0; i < 9; i++)
            {
            w = d[i] + cc;
            d[i] = w & 0x3FFFFFFF;
            cc = (u32)((i32)w >> 30);
            }
        }

    // d = a - b mod p, computed as a - b + 2p. Inputs and result below 2p.
    static void _sub(secret: u32* d, secret: u32* a, secret: u32* b) : constantTime
        {
        secret: u32 w = a[0] - b[0] - 0x00002;
        d[0] = w & 0x3FFFFFFF;
        w = a[1] - b[1] + (u32)((i32)w >> 30);
        d[1] = w & 0x3FFFFFFF;
        w = a[2] - b[2] + (u32)((i32)w >> 30);
        d[2] = w & 0x3FFFFFFF;
        w = a[3] - b[3] + (u32)((i32)w >> 30) + 0x00080;
        d[3] = w & 0x3FFFFFFF;
        w = a[4] - b[4] + (u32)((i32)w >> 30);
        d[4] = w & 0x3FFFFFFF;
        w = a[5] - b[5] + (u32)((i32)w >> 30);
        d[5] = w & 0x3FFFFFFF;
        w = a[6] - b[6] + (u32)((i32)w >> 30) + 0x02000;
        d[6] = w & 0x3FFFFFFF;
        w = a[7] - b[7] + (u32)((i32)w >> 30) - 0x08000;
        d[7] = w & 0x3FFFFFFF;
        w = a[8] - b[8] + (u32)((i32)w >> 30) + 0x20000;
        d[8] = w & 0xFFFF;
        w = w >> 16;
        d[3] = d[3] - (w << 6);
        d[6] = d[6] - (w << 12);
        d[7] = d[7] + (w << 14);
        secret: u32 cc = w;
        for (u32 i = 0; i < 9; i++)
            {
            w = d[i] + cc;
            d[i] = w & 0x3FFFFFFF;
            cc = (u32)((i32)w >> 30);
            }
        }

    // d = t mod p, below 2p, where t holds the 17 column sums of a product
    // of two values below 2p.
    static void _reduce(secret: u32* d, secret: u64* t) : constantTime
        {
        // The columns as eighteen 30-bit words.
        secret: u64 s[18];
        secret: u64 cc = 0;
        for (u32 i = 0; i < 17; i++)
            {
            secret: u64 w = t[i] + cc;
            s[i] = w & (u64)0x3FFFFFFF;
            cc = w >> 30;
            }
        s[17] = cc;

        // A word x at bit 30i >= 256 is reinjected as
        //   x*2^n = x*2^(n-32) - x*2^(n-64) - x*2^(n-160) + x*2^(n-256) mod p,
        // into 64-bit words, so carries can pile up and be propagated once.
        for (u32 i = 17; i >= 9; i--)
            {
            secret: u64 y = s[i];
            s[i - 1] = s[i - 1] + (u64)((i64)y >> 2);
            s[i - 2] = s[i - 2] + ((y << 28) & (u64)0x3FFFFFFF);
            s[i - 2] = s[i - 2] - (u64)((i64)y >> 4);
            s[i - 3] = s[i - 3] - ((y << 26) & (u64)0x3FFFFFFF);
            s[i - 5] = s[i - 5] - (u64)((i64)y >> 10);
            s[i - 6] = s[i - 6] - ((y << 20) & (u64)0x3FFFFFFF);
            s[i - 8] = s[i - 8] + (u64)((i64)y >> 16);
            s[i - 9] = s[i - 9] + ((y << 14) & (u64)0x3FFFFFFF);
            }

        // Signed carries: the top word fits on 39 bits, so the carry out of
        // it is a few bits, and may be negative.
        cc = 0;
        secret: u64 x = 0;
        for (u32 i = 0; i < 9; i++)
            {
            x = s[i] + cc;
            d[i] = (u32)x & 0x3FFFFFFF;
            cc = (u64)((i64)x >> 30);
            }

        // d now holds 256 bits; z is the signed carry beyond 2^256, added
        // back as z*(2^224 - 2^192 - 2^96 + 1). When z is negative, p is
        // added once so the result cannot go negative.
        secret: u32 z = (u32)((i64)x >> 16);
        d[8] = d[8] & 0xFFFF;
        d[3] = d[3] - (z << 6);
        d[6] = d[6] - ((z << 12) & 0x3FFFFFFF);
        d[7] = d[7] - (u32)((i32)z >> 18);
        d[7] = d[7] + ((z << 14) & 0x3FFFFFFF);
        d[8] = d[8] + (u32)((i32)z >> 16);
        secret: u32 c = z >> 31;
        d[0] = d[0] - c;
        d[3] = d[3] + (c << 6);
        d[6] = d[6] + (c << 12);
        d[7] = d[7] - (c << 14);
        d[8] = d[8] + (c << 16);
        for (u32 i = 0; i < 9; i++)
            {
            secret: u32 w = d[i] + z;
            d[i] = w & 0x3FFFFFFF;
            z = (u32)((i32)w >> 30);
            }
        Memory.wipe((pointer)&s[0], 144);
        }

    // d = a * b mod p (inputs below 2p; d may be a or b). Each column is at
    // most nine products of 30-bit limbs, which fits in a u64.
    static void _mul(secret: u32* d, secret: u32* a, secret: u32* b) : constantTime
        {
        secret: u64 t[17];
        for (u32 i = 0; i < 17; i++)
            t[i] = 0;
        for (u32 i = 0; i < 9; i++)
            for (u32 j = 0; j < 9; j++)
                t[i + j] = t[i + j] + (u64)a[i] * (u64)b[j];
        P256._reduce(d, &t[0]);
        Memory.wipe((pointer)&t[0], 136);
        }

    // d = a^2 mod p (input below 2p; d may be a).
    static void _square(secret: u32* d, secret: u32* a) : constantTime
        {
        secret: u64 t[17];
        for (u32 i = 0; i < 17; i++)
            t[i] = 0;
        for (u32 i = 0; i < 9; i++)
            {
            t[i + i] = t[i + i] + (u64)a[i] * (u64)a[i];
            for (u32 j = i + 1; j < 9; j++)
                t[i + j] = t[i + j] + (((u64)a[i] * (u64)a[j]) << 1);
            }
        P256._reduce(d, &t[0]);
        Memory.wipe((pointer)&t[0], 136);
        }

    // Subtract p from d (below 2p) if d >= p. 1 when p was subtracted.
    static secret: u32 _reduceFinal(secret: u32* d) : constantTime
        {
        secret: u32 t[9];
        secret: u32 cc = 0;
        for (u32 i = 0; i < 9; i++)
            {
            secret: u32 w = d[i] - _p256P[i] - cc;
            cc = w >> 31;
            t[i] = w & 0x3FFFFFFF;
            }
        cc = cc ^ 1;
        P256._ccopy(cc, d, &t[0], 9);
        Memory.wipe((pointer)&t[0], 36);
        return cc;
        }

    // 1 when the nine limbs (fully reduced) are all zero.
    static secret: u32 _isZero(secret: u32* a) : constantTime
        {
        secret: u32 acc = 0;
        for (u32 i = 0; i < 9; i++)
            acc = acc | a[i];
        return P256._eq(acc, 0);
        }

    // To affine coordinates, each below p: z becomes 1, or the point at
    // infinity becomes all zero. 1/z is z^(p-2), by square-and-multiply on
    // the public exponent: 32 ones, 31 zeros, a one, 96 zeros, 94 ones, a
    // zero and a one, from the top; t1 = z^(2^31 - 1) sets 31 ones at once.
    static void _toAffine(secret: u32* p) : constantTime
        {
        secret: u32 t[18];
        secret: u32* t1 = &t[0];
        secret: u32* t2 = &t[9];
        P256._copy(t1, p + 18, 9);
        for (u32 i = 0; i < 30; i++)
            {
            P256._square(t1, t1);
            P256._mul(t1, t1, p + 18);
            }
        P256._copy(t2, p + 18, 9);
        for (u32 i = 1; i < 256; i++)
            {
            P256._square(t2, t2);
            if (i == 31 || i == 190 || i == 221 || i == 252)
                P256._mul(t2, t2, t1);
            else if (i == 63 || i == 253 || i == 255)
                P256._mul(t2, t2, p + 18);
            }
        P256._mul(t1, t2, t2);
        P256._mul(p, t1, p);
        P256._mul(t1, t1, t2);
        P256._mul(p + 9, t1, p + 9);
        P256._reduceFinal(p);
        P256._reduceFinal(p + 9);
        P256._mul(p + 18, p + 18, t2);
        P256._reduceFinal(p + 18);
        Memory.wipe((pointer)&t[0], 72);
        }

    // q = 2q, for every point including infinity:
    //   s = 4xy^2, m = 3(x + z^2)(x - z^2),
    //   x' = m^2 - 2s, y' = m(s - x') - 8y^4, z' = 2yz.
    static void _double(secret: u32* q) : constantTime
        {
        secret: u32 t[36];
        secret: u32* t1 = &t[0];
        secret: u32* t2 = &t[9];
        secret: u32* t3 = &t[18];
        secret: u32* t4 = &t[27];
        secret: u32* x = q;
        secret: u32* y = q + 9;
        secret: u32* z = q + 18;
        P256._square(t1, z);
        P256._add(t2, x, t1);
        P256._sub(t1, x, t1);
        P256._mul(t3, t1, t2);
        P256._add(t1, t3, t3);
        P256._add(t1, t3, t1);
        P256._square(t3, y);
        P256._add(t3, t3, t3);
        P256._mul(t2, x, t3);
        P256._add(t2, t2, t2);
        P256._square(x, t1);
        P256._sub(x, x, t2);
        P256._sub(x, x, t2);
        P256._mul(t4, y, z);
        P256._add(z, t4, t4);
        P256._sub(t2, t2, x);
        P256._mul(y, t1, t2);
        P256._square(t4, t3);
        P256._add(t4, t4, t4);
        P256._sub(y, y, t4);
        Memory.wipe((pointer)&t[0], 144);
        }

    // The tail of both additions, from u1 (t1), s1 (t3), u2 (t2), s2 (t4)
    // and z1 * z2 (zz): h = u2 - u1, r = s2 - s1,
    //   x3 = r^2 - h^3 - 2u1h^2, y3 = r(u1h^2 - x3) - s1h^3, z3 = h z1 z2.
    // 0 when r is zero (equal Y coordinates), else 1.
    static secret: u32 _addTail(secret: u32* p, secret: u32* t, secret: u32* zz) : constantTime
        {
        secret: u32* t1 = t;
        secret: u32* t2 = t + 9;
        secret: u32* t3 = t + 18;
        secret: u32* t4 = t + 27;
        secret: u32* t5 = t + 36;
        secret: u32* t6 = t + 45;
        secret: u32* t7 = t + 54;
        P256._sub(t2, t2, t1);
        P256._sub(t4, t4, t3);
        P256._reduceFinal(t4);
        secret: u32 ret = 1 - P256._isZero(t4);
        P256._square(t7, t2);
        P256._mul(t6, t1, t7);
        P256._mul(t5, t7, t2);
        P256._square(p, t4);
        P256._sub(p, p, t5);
        P256._sub(p, p, t6);
        P256._sub(p, p, t6);
        P256._sub(t6, t6, p);
        P256._mul(p + 9, t4, t6);
        P256._mul(t1, t5, t3);
        P256._sub(p + 9, p + 9, t1);
        P256._mul(p + 18, zz, t2);
        return ret;
        }

    // p = p + q, both Jacobian. Wrong (infinity) when p or q is infinity
    // and the other is not, or when p == q; see BearSSL's p256_add. 0 when
    // the two have the same Y coordinate, else 1.
    static secret: u32 _addPoints(secret: u32* p, secret: u32* q) : constantTime
        {
        secret: u32 t[72];
        P256._square(&t[18], q + 18);           // u1 = x1 z2^2, s1 = y1 z2^3
        P256._mul(&t[0], p, &t[18]);
        P256._mul(&t[27], q + 18, &t[18]);
        P256._mul(&t[18], p + 9, &t[27]);
        P256._square(&t[27], p + 18);           // u2 = x2 z1^2, s2 = y2 z1^3
        P256._mul(&t[9], q, &t[27]);
        P256._mul(&t[36], p + 18, &t[27]);
        P256._mul(&t[27], q + 9, &t[36]);
        P256._mul(&t[63], p + 18, q + 18);
        secret: u32 ret = P256._addTail(p, &t[0], &t[63]);
        Memory.wipe((pointer)&t[0], 288);
        return ret;
        }

    // p = p + q, where q is affine (z = 1) and not infinity. Wrong
    // (infinity) when p is infinity or p == q.
    static secret: u32 _addMixed(secret: u32* p, secret: u32* q) : constantTime
        {
        secret: u32 t[72];
        P256._copy(&t[0], p, 9);                // u1 = x1, s1 = y1
        P256._copy(&t[18], p + 9, 9);
        P256._square(&t[27], p + 18);           // u2 = x2 z1^2, s2 = y2 z1^3
        P256._mul(&t[9], q, &t[27]);
        P256._mul(&t[36], p + 18, &t[27]);
        P256._mul(&t[27], q + 9, &t[36]);
        P256._copy(&t[63], p + 18, 9);
        secret: u32 ret = P256._addTail(p, &t[0], &t[63]);
        Memory.wipe((pointer)&t[0], 288);
        return ret;
        }

    // p = the point in 65 bytes (0x04 || X || Y), affine. 1 when it is
    // well formed and on the curve, else 0.
    static secret: u32 _decodePoint(secret: u32* p, secret: u8* src) : constantTime
        {
        secret: u32 t[18];
        secret: u32* t1 = &t[0];
        secret: u32* t2 = &t[9];
        secret: u32 bad = 1 - P256._eq((u32)src[0], 0x04);
        P256._decode(p, src + 1);
        P256._decode(p + 9, src + 33);
        bad = bad | P256._reduceFinal(p);
        bad = bad | P256._reduceFinal(p + 9);
        // y^2 = x^3 - 3x + b
        P256._square(t1, p);
        P256._mul(t1, p, t1);
        P256._square(t2, p + 9);
        P256._sub(t1, t1, p);
        P256._sub(t1, t1, p);
        P256._sub(t1, t1, p);
        P256._add(t1, t1, &_p256B[0]);
        P256._sub(t1, t1, t2);
        P256._reduceFinal(t1);
        bad = bad | (1 - P256._isZero(t1));
        for (u32 i = 18; i < 27; i++)
            p[i] = 0;
        p[18] = 1;
        Memory.wipe((pointer)&t[0], 72);
        return P256._eq(bad, 0);
        }

    // 0x04 || X || Y of an affine point that is not infinity.
    static void _encodePoint(secret: u8* dst, secret: u32* p) : constantTime
        {
        dst[0] = 0x04;
        P256._encode(dst + 1, p);
        P256._encode(dst + 33, p + 9);
        }

    // p = k * p, for a 32-byte big-endian scalar k below n and a point p
    // that is not infinity: two bits at a time against P, 2P and 3P. qz is
    // 1 while q is still infinity; picking T, and whether q becomes T or
    // q + T, are masks.
    static void _mulPoint(secret: u32* p, secret: u8* k) : constantTime
        {
        secret: u32 w[135];
        secret: u32* p2 = &w[0];
        secret: u32* p3 = &w[27];
        secret: u32* q = &w[54];
        secret: u32* tt = &w[81];
        secret: u32* u = &w[108];
        P256._copy(p2, p, 27);
        P256._double(p2);
        P256._copy(p3, p, 27);
        P256._addPoints(p3, p2);
        for (u32 i = 0; i < 27; i++)
            q[i] = 0;
        secret: u32 qz = 1;
        for (u32 i = 0; i < 32; i++)
            {
            for (i32 s = 6; s >= 0; s = s - 2)
                {
                P256._double(q);
                P256._double(q);
                P256._copy(tt, p, 27);
                P256._copy(u, q, 27);
                secret: u32 bits = ((u32)k[i] >> (u32)s) & 3;
                secret: u32 bnz = 1 - P256._eq(bits, 0);
                P256._ccopy(P256._eq(bits, 2), tt, p2, 27);
                P256._ccopy(P256._eq(bits, 3), tt, p3, 27);
                P256._addPoints(u, tt);
                P256._ccopy(bnz & qz, q, tt, 27);
                P256._ccopy(bnz & (qz ^ 1), q, u, 27);
                qz = qz & (bnz ^ 1);
                }
            }
        P256._copy(p, q, 27);
        Memory.wipe((pointer)&w[0], 540);
        }

    // t = idx * G (affine) for idx 1 to 15, reading every table entry.
    static void _lookupG(secret: u32* t, secret: u32 idx) : constantTime
        {
        for (u32 u = 0; u < 18; u++)
            t[u] = 0;
        for (u32 k = 0; k < 15; k++)
            {
            secret: u32 m = 0 - P256._eq(idx, k + 1);
            for (u32 u = 0; u < 18; u++)
                t[u] = t[u] | (m & _p256G[k * 18 + u]);
            }
        for (u32 u = 18; u < 27; u++)
            t[u] = 0;
        t[18] = 1;
        }

    // p = k * G for a 32-byte big-endian scalar k below n: four bits at a
    // time from the table.
    static void _mulGen(secret: u32* p, secret: u8* k) : constantTime
        {
        secret: u32 w[81];
        secret: u32* q = &w[0];
        secret: u32* tt = &w[27];
        secret: u32* u = &w[54];
        for (u32 i = 0; i < 27; i++)
            q[i] = 0;
        secret: u32 qz = 1;
        for (u32 i = 0; i < 32; i++)
            {
            for (u32 s = 0; s < 2; s++)
                {
                P256._double(q);
                P256._double(q);
                P256._double(q);
                P256._double(q);
                secret: u32 bits = ((u32)k[i] >> (4 - 4 * s)) & 0x0F;
                secret: u32 bnz = 1 - P256._eq(bits, 0);
                P256._lookupG(tt, bits);
                P256._copy(u, q, 27);
                P256._addMixed(u, tt);
                P256._ccopy(bnz & qz, q, tt, 27);
                P256._ccopy(bnz & (qz ^ 1), q, u, 27);
                qz = qz & (bnz ^ 1);
                }
            }
        P256._copy(p, q, 27);
        Memory.wipe((pointer)&w[0], 324);
        }

    // Whether 65 bytes are a point on the curve: 0x04 || X || Y, X and Y
    // below p. The point at infinity has no such encoding.
    static bool isPoint(u8* point)
        {
        secret: u32 p[27];
        bool ok = declassify(P256._decodePoint(&p[0], point)) == 1;
        Memory.wipe((pointer)&p[0], 108);
        return ok;
        }

    // Whether a 32-byte big-endian scalar is a valid private key, 1 <= k < n.
    static bool validScalar(secret: u8* k) : constantTime
        {
        secret: u32 borrow = 0;
        secret: u32 acc = 0;
        for (i32 i = 31; i >= 0; i--)
            {
            secret: u32 d = (u32)k[i] - (u32)_p256N[i] - borrow;
            borrow = (d >> 8) & 1;
            acc = acc | (u32)k[i];
            }
        return declassify(borrow & (1 - P256._eq(acc, 0))) == 1;
        }

    // out (65 bytes) = k * G for a scalar 1 <= k < n. False, with out all
    // zero, when the result is infinity (k = 0 or k = n).
    static bool mulGen(secret: u8* out, secret: u8* k) : constantTime
        {
        secret: u32 p[27];
        P256._mulGen(&p[0], k);
        P256._toAffine(&p[0]);
        secret: u32 inf = P256._isZero(&p[18]);
        P256._encodePoint(out, &p[0]);
        for (u32 i = 0; i < 65; i++)
            out[i] = out[i] & (u8)(inf - 1);
        Memory.wipe((pointer)&p[0], 108);
        return declassify(inf) == 0;
        }

    // out (65 bytes) = k * point for a scalar 1 <= k < n. False, with out
    // all zero, when the point is not on the curve or the result is
    // infinity.
    static bool mul(secret: u8* out, u8* point, secret: u8* k) : constantTime
        {
        secret: u32 p[27];
        secret: u32 ok = P256._decodePoint(&p[0], point);
        P256._mulPoint(&p[0], k);
        P256._toAffine(&p[0]);
        ok = ok & (1 - P256._isZero(&p[18]));
        P256._encodePoint(out, &p[0]);
        for (u32 i = 0; i < 65; i++)
            out[i] = out[i] & (u8)(0 - ok);
        Memory.wipe((pointer)&p[0], 108);
        return declassify(ok) == 1;
        }
    }

// A P-256 public key: a point on the curve, other than infinity.
class P256PublicKey
    {
    u8 _bytes[65];

    // The key from its 65-byte uncompressed encoding, 0x04 || X || Y (SEC 1
    // §2.3.3, ANSI X9.63), or null when that is not a point on the curve.
    static P256PublicKey* withX963(Data* d)
        {
        if (d == (Data*)0 || d.length() != 65 || !P256.isPoint(d.bytes()))
            return (P256PublicKey*)0;
        P256PublicKey* k = new P256PublicKey();
        u8* s = d.bytes();
        for (u32 i = 0; i < 65; i++)
            k._bytes[i] = s[i];
        return k;
        }

    Data* x963(void) { return Data.withBytes(&_bytes[0], 65); }

    u8* _raw(void) { return &_bytes[0]; }
    }

// A P-256 private key: a scalar k with 1 <= k < n, 32 bytes big-endian.
class P256PrivateKey
    {
    secret: u8 _bytes[32];

    // A new random key: 32 random bytes, drawn again in the rare case
    // (about 2^-32) that they are not a valid scalar.
    static P256PrivateKey* generate(void)
        {
        P256PrivateKey* k = new P256PrivateKey();
        for (u32 tries = 0; tries < 64; tries++)
            {
            if (!SecureRandom.fill(&k._bytes[0], 32))
                return (P256PrivateKey*)0;
            if (P256.validScalar(&k._bytes[0]))
                return k;
            }
        return (P256PrivateKey*)0;
        }

    // The key with d's 32 bytes as its scalar, or null when d is not 32
    // bytes or the scalar is 0 or not below n.
    static P256PrivateKey* withSecret(secret: Data* d)
        {
        if (declassify(d == (Data*)0) || declassify(d.length()) != 32)
            return (P256PrivateKey*)0;
        secret: u8* s = d.bytes();
        if (!P256.validScalar(s))
            return (P256PrivateKey*)0;
        P256PrivateKey* k = new P256PrivateKey();
        for (u32 i = 0; i < 32; i++)
            k._bytes[i] = s[i];
        return k;
        }

    P256PublicKey* publicKey(void)
        {
        secret: u8 out[65];
        P256.mulGen(&out[0], &_bytes[0]);
        P256PublicKey* p = new P256PublicKey();
        for (u32 i = 0; i < 65; i++)
            p._bytes[i] = declassify(out[i]);
        Memory.wipe((pointer)&out[0], 65);
        return p;
        }

    // The 32-byte shared secret with a peer's public key: the X coordinate
    // of k times the peer's point (SP 800-56A §5.7.1.2), or null when that
    // is the point at infinity.
    secret: Data* sharedSecret(P256PublicKey* peer)
        {
        if (peer == (P256PublicKey*)0)
            return (Data*)0;
        secret: u8 out[65];
        bool ok = P256.mul(&out[0], peer._raw(), &_bytes[0]);
        secret: Data* d = (Data*)0;
        if (ok)
            {
            d = Data.withLength(32);
            secret: u8* o = d.bytes();
            for (u32 i = 0; i < 32; i++)
                o[i] = out[1 + i];
            }
        Memory.wipe((pointer)&out[0], 65);
        return d;
        }

    secret: Data* secretBytes(void)
        {
        secret: Data* d = Data.withLength(32);
        secret: u8* o = d.bytes();
        for (u32 i = 0; i < 32; i++)
            o[i] = _bytes[i];
        return d;
        }
    }
