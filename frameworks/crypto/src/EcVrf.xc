// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// EcVrf.xc — ECVRF on edwards25519 (RFC 9381), both registered Ed25519
// ciphersuites: suite 0x03 ECVRF-EDWARDS25519-SHA512-TAI and suite 0x04
// ECVRF-EDWARDS25519-SHA512-ELL2.
//
//     EcVrfPrivateKey* mine = EcVrfPrivateKey.generate();
//     Data* pk = mine.publicKey().bytes();               // 32 bytes, send it
//     EcVrfPublicKey* peer = EcVrfPublicKey.withBytes(pk); // null if not a valid key
//     Data* alpha = ...;
//     EcVrfResult* r = mine.proveEll2(alpha);            // or proveTai: 80-byte proof, 64-byte beta
//     Data* pi = r.proof();
//     Data* beta = r.beta();
//     Data* same = peer.verifyEll2(alpha, pi);           // 64-byte beta, or null if invalid
//
// The key is an Ed25519 seed (RFC 8032 §5.1.5): the secret scalar x is the
// clamped first half of SHA-512(seed), the nonce prefix the second half, and
// the public key Y = x*B. Proving is :constantTime with the secret scalar,
// nonce and proof scalar s masked; the proof and beta are declassified only
// when they are written out. Verification handles public values only and
// uses the RFC's strict point decoding (canonical encoding), s below the
// group order, and the RFC's validate_key step (Y of small order is refused
// when the key is made, so every EcVrfPublicKey is a validated key).
//
// Suite 0x04 hashes to the curve with RFC 9380's
// edwards25519_XMD:SHA-512_ELL2_NU_ (expand_message_xmd with SHA-512, then
// Elligator 2 in the straight-line form of Appendix G.2.1/G.2.2 and
// cofactor clearing). Suite 0x03 uses RFC 9381 §5.4.1.1 try-and-increment as
// specified: its running time depends on the public key and alpha, as the
// RFC notes, so prefer proveEll2 when the input to the VRF must stay secret.
// The field arithmetic is Field25519.xc; the point arithmetic is
// lib/Ed25519.xc's, through the small public helpers at the end of that file.
#import "Foundation.xc"
#import "Memory.xc"
#import "SecureRandom.xc"
#import "Sha512.xc"
#import "Ed25519.xc"
#import "Field25519.xc"

// Field elements mod 2^255 - 19, 16 limbs of 16 bits (Field25519.xc's
// shape): c1 = sqrt(-486664) with sgn0(c1) = 0 (RFC 9380 Appendix G.2.2);
// c2 = 2^((p+3)/8) and c3 = sqrt(-1) = 2^((p-1)/4) (Appendix G.2.1).
i64 _ecvrfC1[16] = { (i64)32262, (i64)65349, (i64)1194, (i64)52334, (i64)6786, (i64)19325, (i64)54225, (i64)50593,
                     (i64)20350, (i64)1020, (i64)2268, (i64)53883, (i64)1723, (i64)24736, (i64)60916, (i64)3878 };
i64 _ecvrfC2[16] = { (i64)41137, (i64)18958, (i64)6951, (i64)50414, (i64)58488, (i64)44335, (i64)6150, (i64)12099,
                     (i64)55207, (i64)15867, (i64)153, (i64)11085, (i64)57099, (i64)20417, (i64)9344, (i64)11139 };
i64 _ecvrfC3[16] = { (i64)41136, (i64)18958, (i64)6951, (i64)50414, (i64)58488, (i64)44335, (i64)6150, (i64)12099,
                     (i64)55207, (i64)15867, (i64)153, (i64)11085, (i64)57099, (i64)20417, (i64)9344, (i64)11139 };

// The RFC 9380 DST for suite 0x04: "ECVRF_" || h2c_suite_ID_string ||
// suite_string = ASCII "ECVRF_edwards25519_XMD:SHA-512_ELL2_NU_" and 0x04
// (40 bytes).
u8 _ecvrfDst[40] = {
    69, 67, 86, 82, 70, 95, 101, 100, 119, 97, 114, 100, 115, 50, 53, 53,
    49, 57, 95, 88, 77, 68, 58, 83, 72, 65, 45, 53, 49, 50, 95, 69,
    76, 76, 50, 95, 78, 85, 95, 4 };

// The output of proving: the 80-byte proof (Gamma || c || s) and the
// 64-byte VRF output beta.
class EcVrfResult
    {
    Data* _proof;
    Data* _beta;

    Data* proof(void) { return _proof; }
    Data* beta(void) { return _beta; }
    }

// An ECVRF public key: a validated edwards25519 point, the 32-byte encoding
// PK_string.
class EcVrfPublicKey
    {
    u8 _bytes[32];
    i64 _point[64];

    // A key holding d's 32-byte point encoding, or null when d is null, not
    // 32 bytes, is not the canonical encoding of a point on edwards25519,
    // or is a point of small order (the RFC 9381 validate_key check).
    static EcVrfPublicKey* withBytes(Data* d)
        {
        if (d == (Data*)0 || d.length() != 32)
            return (EcVrfPublicKey*)0;
        u8* s = d.bytes();
        i64 p[64];
        if (!Ed25519.decodePoint(&p[0], s))
            return (EcVrfPublicKey*)0;
        if (Ed25519.pointSmallOrder(&p[0]))
            return (EcVrfPublicKey*)0;
        EcVrfPublicKey* k = new EcVrfPublicKey();
        for (u32 i = 0; i < 32; i = i + (u32)1)
            k._bytes[i] = s[i];
        for (u32 i = 0; i < 64; i = i + (u32)1)
            k._point[i] = p[i];
        return k;
        }

    // A copy of the 32-byte public key encoding.
    Data* bytes(void) { return Data.withBytes(&_bytes[0], 32); }

    u8* _raw(void) { return &_bytes[0]; }

    // Verify a proof with suite 0x03 (TAI) or 0x04 (ELL2): the 64-byte VRF
    // output beta, or null when pi is null, not 80 bytes, or invalid. alpha
    // null is refused.
    Data* verifyTai(Data* alpha, Data* pi)
        {
        return EcVrf._verify((u8)3, self, alpha, pi);
        }

    Data* verifyEll2(Data* alpha, Data* pi)
        {
        return EcVrf._verify((u8)4, self, alpha, pi);
        }
    }

// An ECVRF private key: a 32-byte Ed25519 seed, and the secret scalar and
// nonce prefix derived from it.
class EcVrfPrivateKey
    {
    secret: u8 _seed[32];
    secret: u8 _x[32];
    secret: u8 _prefix[32];
    u8 _pk[32];

    static EcVrfPrivateKey* _fromSeed(secret: u8* seed)
        {
        EcVrfPrivateKey* k = new EcVrfPrivateKey();
        for (u32 i = 0; i < 32; i = i + (u32)1)
            k._seed[i] = seed[i];
        secret: u8 h[64];
        Sha512.into(&h[0], &k._seed[0], (u32)32);
        for (u32 i = 0; i < 32; i = i + (u32)1)
            {
            k._x[i] = h[i];
            k._prefix[i] = h[32 + i];
            }
        k._x[0] = k._x[0] & (u8)248;
        k._x[31] = k._x[31] & (u8)127;
        k._x[31] = k._x[31] | (u8)64;
        i64 p[64];
        Ed25519.scalarBase(&p[0], &k._x[0]);
        Ed25519.encodePoint(&k._pk[0], &p[0]);
        Memory.wipe((pointer)&h[0], (u64)64);
        Memory.wipe((pointer)&p[0], (u64)512);
        return k;
        }

    // A new random key (32 random seed bytes), or null if the system's
    // random source fails.
    static EcVrfPrivateKey* generate(void)
        {
        secret: Data* sd = Data.withLength(32);
        secret: u8* sb = sd.bytes();
        if (!SecureRandom.fill(sb, 32))
            return (EcVrfPrivateKey*)0;
        return EcVrfPrivateKey._fromSeed(sb);
        }

    // The key for the 32-byte seed d (secret), or null when d is null or not
    // 32 bytes.
    static EcVrfPrivateKey* withSecret(secret: Data* d)
        {
        if (declassify(d == (Data*)0) || declassify(d.length()) != 32)
            return (EcVrfPrivateKey*)0;
        secret: u8* s = d.bytes();
        return EcVrfPrivateKey._fromSeed(s);
        }

    // The matching public key.
    EcVrfPublicKey* publicKey(void)
        {
        EcVrfPublicKey* p = new EcVrfPublicKey();
        for (u32 i = 0; i < 32; i = i + (u32)1)
            p._bytes[i] = _pk[i];
        Ed25519.decodePoint(&p._point[0], &p._bytes[0]);
        return p;
        }

    // A copy of the 32-byte seed, as a secret Data.
    secret: Data* secretBytes(void)
        {
        secret: Data* d = Data.withLength(32);
        secret: u8* o = d.bytes();
        for (u32 i = 0; i < 32; i = i + (u32)1)
            o[i] = _seed[i];
        return d;
        }

    // ECVRF_prove with suite 0x03 (try-and-increment), or null when alpha
    // is null.
    EcVrfResult* proveTai(Data* alpha)
        {
        if (alpha == (Data*)0)
            return (EcVrfResult*)0;
        return EcVrf._prove((u8)3, &_x[0], &_prefix[0], &_pk[0], alpha);
        }

    // ECVRF_prove with suite 0x04 (Elligator 2), or null when alpha is null.
    EcVrfResult* proveEll2(Data* alpha)
        {
        if (alpha == (Data*)0)
            return (EcVrfResult*)0;
        return EcVrf._prove((u8)4, &_x[0], &_prefix[0], &_pk[0], alpha);
        }
    }

class EcVrf
    {
    // ── Field helpers over Field25519 (16 limbs of 16 bits) ──────────────

    // 1 when a == b in the field, else 0, without a branch.
    static secret: i64 _feEq(secret: i64* a, secret: i64* b) : constantTime
        {
        secret: i64 t[16];
        secret: u8 d[32];
        Field25519.sub(&t[0], a, b);
        Field25519.pack(&d[0], &t[0]);
        secret: u32 acc = (u32)0;
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            acc = acc | (u32)d[i];
        return (i64)((((acc | ((u32)0 - acc)) >> (u32)31) ^ (u32)1));
        }

    // r = c ? b : a, with c 0 or 1.
    static void _feSel(secret: i64* r, secret: i64* a, secret: i64* b, secret: i64 c) : constantTime
        {
        secret: i64 m = (i64)0 - c;
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            r[i] = a[i] ^ (m & (a[i] ^ b[i]));
        }

    // r = -a.
    static void _feNeg(secret: i64* r, secret: i64* a) : constantTime
        {
        secret: i64 z[16];
        Field25519.setSmall(&z[0], (i64)0);
        Field25519.sub(r, &z[0], a);
        }

    // sgn0(a) (RFC 9380 §4.1) for a prime field: the low bit of the
    // canonical representative.
    static secret: i64 _feSgn0(secret: i64* a) : constantTime
        {
        secret: u8 b[32];
        Field25519.pack(&b[0], a);
        return (i64)(b[0] & (u8)1);
        }

    // a^((p-5)/8) = a^(2^252-3), the exponent Elligator 2 needs.
    static void _pow2523(secret: i64* o, secret: i64* a) : constantTime
        {
        secret: i64 c[16];
        Field25519.set(&c[0], a);
        for (i32 k = (i32)250; k >= (i32)0; k = k - (i32)1)
            {
            Field25519.square(&c[0], &c[0]);
            if (k != (i32)1)
                Field25519.mul(&c[0], &c[0], a);
            }
        Field25519.set(o, &c[0]);
        }

    // ── RFC 9380 Elligator 2 for edwards25519 (Appendix G.2.1, G.2.2) ─────

    // map_to_curve_elligator2_edwards25519(u): the point p in extended
    // coordinates (before cofactor clearing).
    static void _mapEll2(secret: i64* p, secret: i64* u) : constantTime
        {
        secret: i64 one[16];
        secret: i64 zero[16];
        secret: i64 jConst[16];
        Field25519.setSmall(&one[0], (i64)1);
        Field25519.setSmall(&zero[0], (i64)0);
        Field25519.setSmall(&jConst[0], (i64)486662);

        // map_to_curve_elligator2_curve25519(u)
        secret: i64 tv1[16];
        secret: i64 tv2[16];
        secret: i64 tv3[16];
        secret: i64 xd[16];
        secret: i64 x1n[16];
        secret: i64 x2n[16];
        secret: i64 gxd[16];
        secret: i64 gx1[16];
        secret: i64 gx2[16];
        secret: i64 y11[16];
        secret: i64 y12[16];
        secret: i64 y21[16];
        secret: i64 y22[16];
        secret: i64 y1[16];
        secret: i64 y2[16];
        secret: i64 xn[16];
        secret: i64 y[16];
        secret: i64 tmp[16];
        secret: i64 neg[16];

        Field25519.square(&tv1[0], u);
        Field25519.add(&tv1[0], &tv1[0], &tv1[0]);        // tv1 = 2*u^2
        Field25519.add(&xd[0], &tv1[0], &one[0]);         // xd = 1 + 2*u^2
        Field25519.setSmall(&x1n[0], (i64)-486662);       // x1n = -J
        Field25519.square(&tv2[0], &xd[0]);
        Field25519.mul(&gxd[0], &tv2[0], &xd[0]);         // gxd = xd^3
        Field25519.mul(&gx1[0], &jConst[0], &tv1[0]);     // gx1 = J*tv1
        Field25519.mul(&gx1[0], &gx1[0], &x1n[0]);
        Field25519.add(&gx1[0], &gx1[0], &tv2[0]);
        Field25519.mul(&gx1[0], &gx1[0], &x1n[0]);        // gx1 = x1n(...)
        Field25519.square(&tv3[0], &gxd[0]);
        Field25519.square(&tv2[0], &tv3[0]);
        Field25519.mul(&tv3[0], &tv3[0], &gxd[0]);
        Field25519.mul(&tv3[0], &tv3[0], &gx1[0]);
        Field25519.mul(&tv2[0], &tv2[0], &tv3[0]);
        EcVrf._pow2523(&y11[0], &tv2[0]);
        Field25519.mul(&y11[0], &y11[0], &tv3[0]);
        Field25519.mul(&y12[0], &y11[0], &_ecvrfC3[0]);
        Field25519.square(&tv2[0], &y11[0]);
        Field25519.mul(&tv2[0], &tv2[0], &gxd[0]);
        secret: i64 e1 = EcVrf._feEq(&tv2[0], &gx1[0]);
        EcVrf._feSel(&y1[0], &y12[0], &y11[0], e1);       // e1 ? y11 : y12
        Field25519.mul(&x2n[0], &x1n[0], &tv1[0]);        // x2n = x1n*tv1
        Field25519.mul(&y21[0], &y11[0], u);
        Field25519.mul(&y21[0], &y21[0], &_ecvrfC2[0]);
        Field25519.mul(&y22[0], &y21[0], &_ecvrfC3[0]);
        Field25519.mul(&gx2[0], &gx1[0], &tv1[0]);        // gx2 = gx1*tv1
        Field25519.square(&tv2[0], &y21[0]);
        Field25519.mul(&tv2[0], &tv2[0], &gxd[0]);
        secret: i64 e2 = EcVrf._feEq(&tv2[0], &gx2[0]);
        EcVrf._feSel(&y2[0], &y22[0], &y21[0], e2);       // e2 ? y21 : y22
        Field25519.square(&tv2[0], &y1[0]);
        Field25519.mul(&tv2[0], &tv2[0], &gxd[0]);
        secret: i64 e3 = EcVrf._feEq(&tv2[0], &gx1[0]);
        EcVrf._feSel(&xn[0], &x2n[0], &x1n[0], e3);       // e3 ? x1n : x2n
        EcVrf._feSel(&y[0], &y2[0], &y1[0], e3);          // e3 ? y1 : y2
        secret: i64 e4 = EcVrf._feSgn0(&y[0]);
        EcVrf._feNeg(&neg[0], &y[0]);
        EcVrf._feSel(&y[0], &y[0], &neg[0], e3 ^ e4);     // fix sign of y

        // Rational map from curve25519 to edwards25519 (G.2.2), with the
        // exception when xd*yd is zero.
        secret: i64 xnE[16];
        secret: i64 xdE[16];
        secret: i64 ynE[16];
        secret: i64 ydE[16];
        secret: i64 invD[16];
        secret: i64 v[16];
        secret: i64 w[16];
        Field25519.mul(&xnE[0], &xn[0], &_ecvrfC1[0]);    // c1 * xMn / yM
        Field25519.mul(&xdE[0], &xd[0], &y[0]);
        Field25519.sub(&ynE[0], &xn[0], &xd[0]);
        Field25519.add(&ydE[0], &xn[0], &xd[0]);
        Field25519.mul(&tmp[0], &xdE[0], &ydE[0]);
        secret: i64 e = EcVrf._feEq(&tmp[0], &zero[0]);
        EcVrf._feSel(&xnE[0], &xnE[0], &zero[0], e);
        EcVrf._feSel(&xdE[0], &xdE[0], &one[0], e);
        EcVrf._feSel(&ynE[0], &ynE[0], &one[0], e);
        EcVrf._feSel(&ydE[0], &ydE[0], &one[0], e);
        Field25519.invert(&invD[0], &xdE[0]);
        Field25519.mul(&v[0], &xnE[0], &invD[0]);
        Field25519.invert(&invD[0], &ydE[0]);
        Field25519.mul(&w[0], &ynE[0], &invD[0]);
        Ed25519.pointFromAffine(p, &v[0], &w[0]);
        }

    // ── Hash to field and expand_message_xmd (SHA-512, 48 bytes) ──────────

    // The 48-byte big-endian integer in ub reduced mod p, as a field
    // element: low 256 bits plus 38 times the high 128 bits (2^256 = 38 mod
    // p).
    static void _fieldFromBE48(secret: i64* u, u8* ub) : constantTime
        {
        secret: i64 lo[16];
        secret: i64 hi[16];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            {
            lo[i] = (i64)ub[47 - 2 * i] | ((i64)ub[46 - 2 * i] << 8);
            hi[i] = (i64)0;
            }
        for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1)
            hi[i] = (i64)38 * ((i64)ub[15 - 2 * i] | ((i64)ub[14 - 2 * i] << 8));
        Field25519.add(&lo[0], &lo[0], &hi[0]);
        Field25519.carry(&lo[0]);
        Field25519.carry(&lo[0]);
        Field25519.set(u, &lo[0]);
        }

    // expand_message_xmd(SHA-512) of salt || alpha to 48 bytes, with the
    // suite 0x04 DST. sha512 has b_in_bytes = 64, s_in_bytes = 128, so the
    // output is b_1 truncated to 48 bytes.
    static void _expandXmd48(secret: u8* out48, u8* salt, u32 saltLen, u8* alpha, u32 alphaLen) : constantTime
        {
        u32 mlen = saltLen + alphaLen;
        u32 total = (u32)128 + mlen + (u32)2 + (u32)1 + (u32)40 + (u32)1;
        u8* b = new u8[total];
        for (u32 i = (u32)0; i < (u32)128; i = i + (u32)1)
            b[i] = (u8)0;
        for (u32 i = (u32)0; i < saltLen; i = i + (u32)1)
            b[(u32)128 + i] = salt[i];
        for (u32 i = (u32)0; i < alphaLen; i = i + (u32)1)
            b[(u32)128 + saltLen + i] = alpha[i];
        u32 pos = (u32)128 + mlen;
        b[pos] = (u8)0;
        b[pos + (u32)1] = (u8)48;              // len_in_bytes = 48, big-endian
        b[pos + (u32)2] = (u8)0;
        for (u32 i = (u32)0; i < (u32)40; i = i + (u32)1)
            b[pos + (u32)3 + i] = _ecvrfDst[i];
        b[pos + (u32)43] = (u8)40;             // DST_prime length
        u8 b0[64];
        Sha512.into(&b0[0], b, total);
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
            b[i] = b0[i];
        b[(u32)64] = (u8)1;
        for (u32 i = (u32)0; i < (u32)40; i = i + (u32)1)
            b[(u32)65 + i] = _ecvrfDst[i];
        b[(u32)105] = (u8)40;
        u8 b1[64];
        Sha512.into(&b1[0], b, (u32)106);
        for (u32 i = (u32)0; i < (u32)48; i = i + (u32)1)
            out48[i] = b1[i];
        Memory.wipe((pointer)b, (u64)total);
        Memory.wipe((pointer)&b0[0], (u64)64);
        Memory.wipe((pointer)&b1[0], (u64)64);
        delete b;
        }

    // ── ECVRF_hash_to_curve for the two suites ───────────────────────────

    // Suite 0x03: ECVRF_encode_to_curve_try_and_increment (§5.4.1.1):
    // SHA-512(suite || 0x01 || salt || alpha || ctr || 0x00), the first 32
    // bytes decoded as a point, times the cofactor 8, until not invalid and
    // not the identity.
    static void _encodeTai(i64* h, u8* salt, u32 saltLen, u8* alpha, u32 alphaLen)
        {
        u32 total = (u32)1 + (u32)1 + saltLen + alphaLen + (u32)1 + (u32)1;
        u8* b = new u8[total];
        b[0] = (u8)3;
        b[1] = (u8)1;
        for (u32 i = (u32)0; i < saltLen; i = i + (u32)1)
            b[(u32)2 + i] = salt[i];
        for (u32 i = (u32)0; i < alphaLen; i = i + (u32)1)
            b[(u32)2 + saltLen + i] = alpha[i];
        b[total - (u32)1] = (u8)0;
        u8 eight[32];
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            eight[i] = (u8)0;
        eight[0] = (u8)8;
        u8 hash[64];
        u8 enc[32];
        for (u32 ctr = (u32)0; ctr < (u32)256; ctr = ctr + (u32)1)
            {
            b[total - (u32)2] = (u8)ctr;
            Sha512.into(&hash[0], b, total);
            i64 cand[64];
            if (Ed25519.decodePoint(&cand[0], &hash[0]))
                {
                Ed25519.pointMul(h, &cand[0], &eight[0]);
                Ed25519.encodePoint(&enc[0], h);
                bool identity = (enc[0] == (u8)1);
                for (u32 i = (u32)1; i < (u32)32; i = i + (u32)1)
                    if (enc[i] != (u8)0)
                        identity = false;
                if (!identity)
                    {
                    Memory.wipe((pointer)b, (u64)total);
                    delete b;
                    return;
                    }
                }
            }
        // Unreachable for SHA-512's random outputs; leave the identity.
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
            h[i] = (i64)0;
        h[16] = (i64)1;
        h[32] = (i64)1;
        Memory.wipe((pointer)b, (u64)total);
        delete b;
        }

    // Suite 0x04: ECVRF_encode_to_curve_h2c_suite (§5.4.1.2) with
    // edwards25519_XMD:SHA-512_ELL2_NU_: expand to 48 bytes, reduce mod p,
    // Elligator 2, clear the cofactor (8*Q).
    static void _encodeEll2(secret: i64* h, u8* salt, u32 saltLen, u8* alpha, u32 alphaLen) : constantTime
        {
        secret: u8 ub[48];
        EcVrf._expandXmd48(&ub[0], salt, saltLen, alpha, alphaLen);
        secret: i64 u[16];
        EcVrf._fieldFromBE48(&u[0], &ub[0]);
        secret: i64 q[64];
        EcVrf._mapEll2(&q[0], &u[0]);
        secret: u8 eight[32];
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            eight[i] = (u8)0;
        eight[0] = (u8)8;
        Ed25519.pointMul(h, &q[0], &eight[0]);
        }

    static void _encodeToCurve(i64* h, u8 suite, u8* salt, u32 saltLen, u8* alpha, u32 alphaLen)
        {
        if (suite == (u8)3)
            EcVrf._encodeTai(h, salt, saltLen, alpha, alphaLen);
        else
            EcVrf._encodeEll2(h, salt, saltLen, alpha, alphaLen);
        }

    // ── Challenge, proof to hash, proving and verifying ──────────────────

    // ECVRF_challenge_generation (§5.4.3): the first 16 bytes of
    // SHA-512(suite || 0x02 || Y || H || Gamma || U || V || 0x00).
    static void _challenge(u8* c16, u8 suite, u8* encY, u8* encH, u8* encGamma, u8* encU, u8* encV)
        {
        u8 b[163];
        b[0] = suite;
        b[1] = (u8)2;
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            {
            b[(u32)2 + i] = encY[i];
            b[(u32)34 + i] = encH[i];
            b[(u32)66 + i] = encGamma[i];
            b[(u32)98 + i] = encU[i];
            b[(u32)130 + i] = encV[i];
            }
        b[162] = (u8)0;
        u8 hash[64];
        Sha512.into(&hash[0], &b[0], (u32)163);
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            c16[i] = hash[i];
        }

    // ECVRF_proof_to_hash (§5.2): SHA-512(suite || 0x03 || 8*Gamma || 0x00),
    // 64 bytes.
    static Data* _proofToHash(u8 suite, i64* gamma)
        {
        u8 eight[32];
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            eight[i] = (u8)0;
        eight[0] = (u8)8;
        i64 g8[64];
        Ed25519.pointMul(&g8[0], gamma, &eight[0]);
        u8 enc[32];
        Ed25519.encodePoint(&enc[0], &g8[0]);
        u8 b[35];
        b[0] = suite;
        b[1] = (u8)3;
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            b[(u32)2 + i] = enc[i];
        b[34] = (u8)0;
        Data* beta = Data.withLength(64);
        Sha512.into(beta.bytes(), &b[0], (u32)35);
        Memory.wipe((pointer)&g8[0], (u64)512);
        return beta;
        }

    static EcVrfResult* _prove(u8 suite, secret: u8* x, secret: u8* prefix, u8* pk, Data* alpha) : constantTime
        {
        u8* ab = alpha.bytes();
        u32 n = alpha.length();
        i64 H[64];
        u8 hstr[32];
        EcVrf._encodeToCurve(&H[0], suite, pk, (u32)32, ab, n);
        Ed25519.encodePoint(&hstr[0], &H[0]);
        i64 gamma[64];
        Ed25519.pointMul(&gamma[0], &H[0], x);
        u8 gammaS[32];
        Ed25519.encodePoint(&gammaS[0], &gamma[0]);

        // k = ECVRF_nonce_generation_RFC8032(SK, h_string) mod q.
        secret: u8 kb[64];
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            {
            kb[i] = prefix[i];
            kb[32 + i] = hstr[i];
            }
        secret: u8 k64[64];
        Sha512.into(&k64[0], &kb[0], (u32)64);
        Ed25519.scalarReduce(&k64[0]);
        i64 U[64];
        Ed25519.scalarBase(&U[0], &k64[0]);
        u8 uS[32];
        Ed25519.encodePoint(&uS[0], &U[0]);
        i64 V[64];
        Ed25519.pointMul(&V[0], &H[0], &k64[0]);
        u8 vS[32];
        Ed25519.encodePoint(&vS[0], &V[0]);

        u8 c[16];
        EcVrf._challenge(&c[0], suite, pk, &hstr[0], &gammaS[0], &uS[0], &vS[0]);

        // s = (k + c*x) mod q.
        secret: i64 work[64];
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
            work[i] = (i64)0;
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            work[i] = (i64)k64[i];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            for (u32 j = (u32)0; j < (u32)32; j = j + (u32)1)
                work[i + j] = work[i + j] + (i64)c[i] * (i64)x[j];
        secret: u8 sS[32];
        Ed25519.scalarModL(&sS[0], &work[0]);

        Data* pi = Data.withLength(80);
        u8* pb = pi.bytes();
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            pb[i] = gammaS[i];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            pb[32 + i] = c[i];
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            pb[48 + i] = declassify(sS[i]);
        Data* beta = EcVrf._proofToHash(suite, &gamma[0]);
        Memory.wipe((pointer)&kb[0], (u64)64);
        Memory.wipe((pointer)&k64[0], (u64)64);
        Memory.wipe((pointer)&sS[0], (u64)32);
        Memory.wipe((pointer)&work[0], (u64)512);
        Memory.wipe((pointer)&gamma[0], (u64)512);
        Memory.wipe((pointer)&U[0], (u64)512);
        Memory.wipe((pointer)&V[0], (u64)512);
        EcVrfResult* r = new EcVrfResult();
        r._proof = pi;
        r._beta = beta;
        return r;
        }

    static Data* _verify(u8 suite, EcVrfPublicKey* pub, Data* alpha, Data* pi)
        {
        if (alpha == (Data*)0 || pi == (Data*)0 || pi.length() != 80)
            return (Data*)0;
        u8* pb = pi.bytes();
        i64 gamma[64];
        if (!Ed25519.decodePoint(&gamma[0], pb))
            return (Data*)0;
        u8* s = pb + (u32)48;
        if (!Ed25519.scalarBelowL(s))
            return (Data*)0;
        u8* c = pb + (u32)32;
        i64 H[64];
        u8 hstr[32];
        EcVrf._encodeToCurve(&H[0], suite, pub._raw(), (u32)32, alpha.bytes(), alpha.length());
        Ed25519.encodePoint(&hstr[0], &H[0]);

        u8 c32[32];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            c32[i] = c[i];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            c32[16 + i] = (u8)0;

        // U = s*B - c*Y.
        i64 Yneg[64];
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
            Yneg[i] = pub._point[i];
        Ed25519.pointNegate(&Yneg[0]);
        i64 cNegY[64];
        Ed25519.pointMul(&cNegY[0], &Yneg[0], &c32[0]);
        i64 U[64];
        Ed25519.scalarBase(&U[0], s);
        Ed25519.pointAdd(&U[0], &cNegY[0]);

        // V = s*H - c*Gamma.
        i64 gammaNeg[64];
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
            gammaNeg[i] = gamma[i];
        Ed25519.pointNegate(&gammaNeg[0]);
        i64 cNegGamma[64];
        Ed25519.pointMul(&cNegGamma[0], &gammaNeg[0], &c32[0]);
        i64 V[64];
        Ed25519.pointMul(&V[0], &H[0], s);
        Ed25519.pointAdd(&V[0], &cNegGamma[0]);

        u8 uEnc[32];
        u8 vEnc[32];
        Ed25519.encodePoint(&uEnc[0], &U[0]);
        Ed25519.encodePoint(&vEnc[0], &V[0]);
        u8 cp[16];
        EcVrf._challenge(&cp[0], suite, pub._raw(), &hstr[0], pb, &uEnc[0], &vEnc[0]);
        u32 diff = (u32)0;
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            diff = diff | (u32)(cp[i] ^ c[i]);
        if (diff != (u32)0)
            return (Data*)0;
        return EcVrf._proofToHash(suite, &gamma[0]);
        }
    }
