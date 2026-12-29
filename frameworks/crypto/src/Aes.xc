// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.
//
// The bitsliced AES below follows BearSSL's aes_ct (src/symcipher/aes_ct.c,
// aes_ct_enc.c, commit a8f933a27b14eaf3a348fe9b294bf4262dbb216c):
//   Copyright (c) 2016 Thomas Pornin
//   Permission is hereby granted, free of charge, to any person obtaining a
//   copy of this software and associated documentation files (the
//   "Software"), to deal in the Software without restriction, including
//   without limitation the rights to use, copy, modify, merge, publish,
//   distribute, sublicense, and/or sell copies of the Software, and to permit
//   persons to whom the Software is furnished to do so, subject to the
//   following conditions: The above copyright notice and this permission
//   notice shall be included in all copies or substantial portions of the
//   Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND.

// Aes.xc — the AES block cipher (FIPS 197), encryption only, with 128-, 192-
// or 256-bit keys, in constant time: the S-box is Boyar and Peralta's
// circuit evaluated on bitsliced words, so no table is indexed by key or
// data, and every step is :constantTime. Two blocks go through at once.
//
//     Aes* a = new Aes();
//     a.start(key, 32);            // false for a length other than 16, 24, 32
//     a.encrypt(&out[0], &in[0]);  // one 16-byte block
//
// The expanded key is secret: (wiped when the object is freed).
// Aes.fipsSchedule gives the standard byte schedule, for the hardware path
// AesGcm takes when Aes.hardware() says the CPU has one.
#import "Foundation.xc"
#import "Memory.xc"

u8 _aesRcon[10] = { 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1B, 0x36 };

// Aes.caps' answer, and whether it has been read.
u32 _aesCaps = 0;
bool _aesCapsRead = false;

class Aes
    {
    secret: u32 _skey[120];
    u32 _rounds;

    // The CPU's crypto instructions, as xcc reports them: bit 0 AES, bit 1
    // carry-less multiply, bit 2 SHA-256. Read once, at the first call.
    // XC_CRYPTO_SOFT=1 in the environment makes it 0, so everything runs in
    // software (for tests, and to compare the two paths); it never turns
    // hardware on.
    static u32 caps(void)
        {
        if (!_aesCapsRead)
            {
            u32 c = __xc_crypto_caps();
#if ARCH_arm64 || ARCH_x86_64
            u8* soft = _xt_getenv("XC_CRYPTO_SOFT");
            if (soft != (u8*)0 && soft[0] == (u8)'1' && soft[1] == (u8)0)
                c = 0;
#endif
            _aesCaps = c;
            _aesCapsRead = true;
            }
        return _aesCaps;
        }

    // AES-GCM's hardware path: AES and carry-less multiply both present.
    static bool hardware(void)
        {
        u32 c = Aes.caps();
        return (c & 1) != 0 && (c & 2) != 0;
        }

    static secret: u32 _ld32(secret: u8* p) : constantTime
        {
        return (u32)p[0] | ((u32)p[1] << 8) | ((u32)p[2] << 16) | ((u32)p[3] << 24);
        }

    static void _st32(secret: u8* p, secret: u32 v) : constantTime
        {
        p[0] = (u8)v;
        p[1] = (u8)(v >> 8);
        p[2] = (u8)(v >> 16);
        p[3] = (u8)(v >> 24);
        }

    // Boyar and Peralta's AES S-box on eight bitsliced words.
    static void _sbox(secret: u32* q) : constantTime
        {
        secret: u32 x0 = q[7];
        secret: u32 x1 = q[6];
        secret: u32 x2 = q[5];
        secret: u32 x3 = q[4];
        secret: u32 x4 = q[3];
        secret: u32 x5 = q[2];
        secret: u32 x6 = q[1];
        secret: u32 x7 = q[0];
        secret: u32 y14 = x3 ^ x5;
        secret: u32 y13 = x0 ^ x6;
        secret: u32 y9 = x0 ^ x3;
        secret: u32 y8 = x0 ^ x5;
        secret: u32 t0 = x1 ^ x2;
        secret: u32 y1 = t0 ^ x7;
        secret: u32 y4 = y1 ^ x3;
        secret: u32 y12 = y13 ^ y14;
        secret: u32 y2 = y1 ^ x0;
        secret: u32 y5 = y1 ^ x6;
        secret: u32 y3 = y5 ^ y8;
        secret: u32 t1 = x4 ^ y12;
        secret: u32 y15 = t1 ^ x5;
        secret: u32 y20 = t1 ^ x1;
        secret: u32 y6 = y15 ^ x7;
        secret: u32 y10 = y15 ^ t0;
        secret: u32 y11 = y20 ^ y9;
        secret: u32 y7 = x7 ^ y11;
        secret: u32 y17 = y10 ^ y11;
        secret: u32 y19 = y10 ^ y8;
        secret: u32 y16 = t0 ^ y11;
        secret: u32 y21 = y13 ^ y16;
        secret: u32 y18 = x0 ^ y16;
        secret: u32 t2 = y12 & y15;
        secret: u32 t3 = y3 & y6;
        secret: u32 t4 = t3 ^ t2;
        secret: u32 t5 = y4 & x7;
        secret: u32 t6 = t5 ^ t2;
        secret: u32 t7 = y13 & y16;
        secret: u32 t8 = y5 & y1;
        secret: u32 t9 = t8 ^ t7;
        secret: u32 t10 = y2 & y7;
        secret: u32 t11 = t10 ^ t7;
        secret: u32 t12 = y9 & y11;
        secret: u32 t13 = y14 & y17;
        secret: u32 t14 = t13 ^ t12;
        secret: u32 t15 = y8 & y10;
        secret: u32 t16 = t15 ^ t12;
        secret: u32 t17 = t4 ^ t14;
        secret: u32 t18 = t6 ^ t16;
        secret: u32 t19 = t9 ^ t14;
        secret: u32 t20 = t11 ^ t16;
        secret: u32 t21 = t17 ^ y20;
        secret: u32 t22 = t18 ^ y19;
        secret: u32 t23 = t19 ^ y21;
        secret: u32 t24 = t20 ^ y18;
        secret: u32 t25 = t21 ^ t22;
        secret: u32 t26 = t21 & t23;
        secret: u32 t27 = t24 ^ t26;
        secret: u32 t28 = t25 & t27;
        secret: u32 t29 = t28 ^ t22;
        secret: u32 t30 = t23 ^ t24;
        secret: u32 t31 = t22 ^ t26;
        secret: u32 t32 = t31 & t30;
        secret: u32 t33 = t32 ^ t24;
        secret: u32 t34 = t23 ^ t33;
        secret: u32 t35 = t27 ^ t33;
        secret: u32 t36 = t24 & t35;
        secret: u32 t37 = t36 ^ t34;
        secret: u32 t38 = t27 ^ t36;
        secret: u32 t39 = t29 & t38;
        secret: u32 t40 = t25 ^ t39;
        secret: u32 t41 = t40 ^ t37;
        secret: u32 t42 = t29 ^ t33;
        secret: u32 t43 = t29 ^ t40;
        secret: u32 t44 = t33 ^ t37;
        secret: u32 t45 = t42 ^ t41;
        secret: u32 z0 = t44 & y15;
        secret: u32 z1 = t37 & y6;
        secret: u32 z2 = t33 & x7;
        secret: u32 z3 = t43 & y16;
        secret: u32 z4 = t40 & y1;
        secret: u32 z5 = t29 & y7;
        secret: u32 z6 = t42 & y11;
        secret: u32 z7 = t45 & y17;
        secret: u32 z8 = t41 & y10;
        secret: u32 z9 = t44 & y12;
        secret: u32 z10 = t37 & y3;
        secret: u32 z11 = t33 & y4;
        secret: u32 z12 = t43 & y13;
        secret: u32 z13 = t40 & y5;
        secret: u32 z14 = t29 & y2;
        secret: u32 z15 = t42 & y9;
        secret: u32 z16 = t45 & y14;
        secret: u32 z17 = t41 & y8;
        secret: u32 t46 = z15 ^ z16;
        secret: u32 t47 = z10 ^ z11;
        secret: u32 t48 = z5 ^ z13;
        secret: u32 t49 = z9 ^ z10;
        secret: u32 t50 = z2 ^ z12;
        secret: u32 t51 = z2 ^ z5;
        secret: u32 t52 = z7 ^ z8;
        secret: u32 t53 = z0 ^ z3;
        secret: u32 t54 = z6 ^ z7;
        secret: u32 t55 = z16 ^ z17;
        secret: u32 t56 = z12 ^ t48;
        secret: u32 t57 = t50 ^ t53;
        secret: u32 t58 = z4 ^ t46;
        secret: u32 t59 = z3 ^ t54;
        secret: u32 t60 = t46 ^ t57;
        secret: u32 t61 = z14 ^ t57;
        secret: u32 t62 = t52 ^ t58;
        secret: u32 t63 = t49 ^ t58;
        secret: u32 t64 = z4 ^ t59;
        secret: u32 t65 = t61 ^ t62;
        secret: u32 t66 = z1 ^ t63;
        secret: u32 s0 = t59 ^ t63;
        secret: u32 s6 = t56 ^ ~t62;
        secret: u32 s7 = t48 ^ ~t60;
        secret: u32 t67 = t64 ^ t65;
        secret: u32 s3 = t53 ^ t66;
        secret: u32 s4 = t51 ^ t66;
        secret: u32 s5 = t47 ^ t65;
        secret: u32 s1 = t64 ^ ~s3;
        secret: u32 s2 = t55 ^ ~t67;
        q[7] = s0;
        q[6] = s1;
        q[5] = s2;
        q[4] = s3;
        q[3] = s4;
        q[2] = s5;
        q[1] = s6;
        q[0] = s7;
        }

    static void _swap(secret: u32* q, u32 i, u32 j, u32 cl, u32 ch, u32 s) : constantTime
        {
        secret: u32 a = q[i];
        secret: u32 b = q[j];
        q[i] = (a & cl) | ((b & cl) << s);
        q[j] = ((a & ch) >> s) | (b & ch);
        }

    // Between bytes and the bitsliced form, both ways.
    static void _ortho(secret: u32* q) : constantTime
        {
        Aes._swap(q, 0, 1, 0x55555555, 0xAAAAAAAA, 1);
        Aes._swap(q, 2, 3, 0x55555555, 0xAAAAAAAA, 1);
        Aes._swap(q, 4, 5, 0x55555555, 0xAAAAAAAA, 1);
        Aes._swap(q, 6, 7, 0x55555555, 0xAAAAAAAA, 1);
        Aes._swap(q, 0, 2, 0x33333333, 0xCCCCCCCC, 2);
        Aes._swap(q, 1, 3, 0x33333333, 0xCCCCCCCC, 2);
        Aes._swap(q, 4, 6, 0x33333333, 0xCCCCCCCC, 2);
        Aes._swap(q, 5, 7, 0x33333333, 0xCCCCCCCC, 2);
        Aes._swap(q, 0, 4, 0x0F0F0F0F, 0xF0F0F0F0, 4);
        Aes._swap(q, 1, 5, 0x0F0F0F0F, 0xF0F0F0F0, 4);
        Aes._swap(q, 2, 6, 0x0F0F0F0F, 0xF0F0F0F0, 4);
        Aes._swap(q, 3, 7, 0x0F0F0F0F, 0xF0F0F0F0, 4);
        }

    static secret: u32 _subWord(secret: u32 x) : constantTime
        {
        secret: u32 q[8];
        for (u32 i = 0; i < 8; i++)
            q[i] = x;
        Aes._ortho(&q[0]);
        Aes._sbox(&q[0]);
        Aes._ortho(&q[0]);
        secret: u32 r = q[0];
        Memory.wipe((pointer)&q[0], 32);
        return r;
        }

    // The key expansion of FIPS 197 §5.2: w[0 .. 4 * (rounds + 1) - 1],
    // each word loaded little-endian from its four bytes, so _st32 gives
    // back the standard bytes. The rounds, or 0 for a key that is not 16, 24
    // or 32 bytes (w is then untouched). w holds up to 60 words.
    static u32 _expand(secret: u32* w, secret: u8* key, u32 n) : constantTime
        {
        u32 rounds = 0;
        if (n == 16)
            rounds = 10;
        else if (n == 24)
            rounds = 12;
        else if (n == 32)
            rounds = 14;
        else
            return 0;
        u32 nk = n >> 2;
        u32 nkf = (rounds + 1) << 2;
        secret: u32 tmp = 0;
        for (u32 i = 0; i < nk; i++)
            {
            tmp = Aes._ld32(key + (i << 2));
            w[i] = tmp;
            }
        u32 j = 0;
        u32 k = 0;
        for (u32 i = nk; i < nkf; i++)
            {
            if (j == 0)
                {
                tmp = (tmp << 24) | (tmp >> 8);
                tmp = Aes._subWord(tmp) ^ (u32)_aesRcon[k];
                }
            else if (nk > 6 && j == 4)
                tmp = Aes._subWord(tmp);
            tmp = tmp ^ w[i - nk];
            w[i] = tmp;
            j = j + 1;
            if (j == nk)
                {
                j = 0;
                k = k + 1;
                }
            }
        tmp = 0;
        return rounds;
        }

    // The round keys as FIPS 197 lays them out, w[0] first: 16 * (rounds + 1)
    // bytes (at most 240) into out, the schedule the CPUs' AES instructions
    // take. The S-box is the bitsliced one, as for start. The rounds, or 0
    // for a key that is not 16, 24 or 32 bytes (out is then untouched).
    static u32 fipsSchedule(secret: u8* out, secret: u8* key, u32 n) : constantTime
        {
        secret: u32 w[60];
        u32 rounds = Aes._expand(&w[0], key, n);
        u32 nkf = rounds != 0 ? (rounds + 1) << 2 : 0;
        for (u32 i = 0; i < nkf; i++)
            Aes._st32(out + (i << 2), w[i]);
        Memory.wipe((pointer)&w[0], 240);
        return rounds;
        }

    // Take a key of 16, 24 or 32 bytes; false for any other length.
    bool start(secret: u8* key, u32 n) : constantTime
        {
        secret: u32 w[60];
        u32 rounds = Aes._expand(&w[0], key, n);
        if (rounds == 0)
            return false;
        u32 nkf = (rounds + 1) << 2;
        secret: u32 sk[120];
        secret: u32 comp[60];
        for (u32 i = 0; i < nkf; i++)
            {
            sk[(i << 1)] = w[i];
            sk[(i << 1) + 1] = w[i];
            }
        for (u32 i = 0; i < nkf; i = i + 4)
            Aes._ortho(&sk[i << 1]);
        for (u32 i = 0; i < nkf; i++)
            comp[i] = (sk[i << 1] & 0x55555555) | (sk[(i << 1) + 1] & 0xAAAAAAAA);
        // The compressed schedule expanded to the bitsliced round keys.
        for (u32 u = 0; u < nkf; u++)
            {
            secret: u32 x = comp[u] & 0x55555555;
            secret: u32 y = comp[u] & 0xAAAAAAAA;
            _skey[u << 1] = x | (x << 1);
            _skey[(u << 1) + 1] = y | (y >> 1);
            }
        _rounds = rounds;
        Memory.wipe((pointer)&w[0], 240);
        Memory.wipe((pointer)&sk[0], 480);
        Memory.wipe((pointer)&comp[0], 240);
        return true;
        }

    void _addRoundKey(secret: u32* q, u32 at) : constantTime
        {
        for (u32 i = 0; i < 8; i++)
            q[i] = q[i] ^ _skey[at + i];
        }

    static void _shiftRows(secret: u32* q) : constantTime
        {
        for (u32 i = 0; i < 8; i++)
            {
            secret: u32 x = q[i];
            q[i] = (x & 0x000000FF)
                 | ((x & 0x0000FC00) >> 2) | ((x & 0x00000300) << 6)
                 | ((x & 0x00F00000) >> 4) | ((x & 0x000F0000) << 4)
                 | ((x & 0xC0000000) >> 6) | ((x & 0x3F000000) << 2);
            }
        }

    static secret: u32 _rotr16(secret: u32 x) : constantTime { return (x << 16) | (x >> 16); }

    static void _mixColumns(secret: u32* q) : constantTime
        {
        secret: u32 q0 = q[0];
        secret: u32 q1 = q[1];
        secret: u32 q2 = q[2];
        secret: u32 q3 = q[3];
        secret: u32 q4 = q[4];
        secret: u32 q5 = q[5];
        secret: u32 q6 = q[6];
        secret: u32 q7 = q[7];
        secret: u32 r0 = (q0 >> 8) | (q0 << 24);
        secret: u32 r1 = (q1 >> 8) | (q1 << 24);
        secret: u32 r2 = (q2 >> 8) | (q2 << 24);
        secret: u32 r3 = (q3 >> 8) | (q3 << 24);
        secret: u32 r4 = (q4 >> 8) | (q4 << 24);
        secret: u32 r5 = (q5 >> 8) | (q5 << 24);
        secret: u32 r6 = (q6 >> 8) | (q6 << 24);
        secret: u32 r7 = (q7 >> 8) | (q7 << 24);
        q[0] = q7 ^ r7 ^ r0 ^ Aes._rotr16(q0 ^ r0);
        q[1] = q0 ^ r0 ^ q7 ^ r7 ^ r1 ^ Aes._rotr16(q1 ^ r1);
        q[2] = q1 ^ r1 ^ r2 ^ Aes._rotr16(q2 ^ r2);
        q[3] = q2 ^ r2 ^ q7 ^ r7 ^ r3 ^ Aes._rotr16(q3 ^ r3);
        q[4] = q3 ^ r3 ^ q7 ^ r7 ^ r4 ^ Aes._rotr16(q4 ^ r4);
        q[5] = q4 ^ r4 ^ r5 ^ Aes._rotr16(q5 ^ r5);
        q[6] = q5 ^ r5 ^ r6 ^ Aes._rotr16(q6 ^ r6);
        q[7] = q6 ^ r6 ^ r7 ^ Aes._rotr16(q7 ^ r7);
        }

    // Two blocks, a and b, each 16 bytes in and out (out may be src).
    void encrypt2(secret: u8* outA, secret: u8* inA, secret: u8* outB, secret: u8* inB) : constantTime
        {
        secret: u32 q[8];
        for (u32 i = 0; i < 4; i++)
            {
            q[i << 1] = Aes._ld32(inA + (i << 2));
            q[(i << 1) + 1] = Aes._ld32(inB + (i << 2));
            }
        Aes._ortho(&q[0]);
        self._addRoundKey(&q[0], 0);
        for (u32 u = 1; u < _rounds; u++)
            {
            Aes._sbox(&q[0]);
            Aes._shiftRows(&q[0]);
            Aes._mixColumns(&q[0]);
            self._addRoundKey(&q[0], u << 3);
            }
        Aes._sbox(&q[0]);
        Aes._shiftRows(&q[0]);
        self._addRoundKey(&q[0], _rounds << 3);
        Aes._ortho(&q[0]);
        for (u32 i = 0; i < 4; i++)
            {
            Aes._st32(outA + (i << 2), q[i << 1]);
            Aes._st32(outB + (i << 2), q[(i << 1) + 1]);
            }
        Memory.wipe((pointer)&q[0], 32);
        }

    // One 16-byte block (out may be src).
    void encrypt(secret: u8* out, secret: u8* src) : constantTime
        {
        secret: u8 spare[16];
        for (u32 i = 0; i < 16; i++)
            spare[i] = 0;
        self.encrypt2(out, src, &spare[0], &spare[0]);
        Memory.wipe((pointer)&spare[0], 16);
        }
    }
