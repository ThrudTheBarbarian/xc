// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// Ed25519.xc — Ed25519 signatures (RFC 8032): a 32-byte private seed, a
// 32-byte public key, a 64-byte signature over a message of any length.
//
//     u8 seed[32];  SecureRandom.fill(&seed[0], (u32)32);
//     Data* pub = Ed25519.publicKey(&seed[0]);
//     Data* sig = Ed25519.sign(msg, n, &seed[0]);
//     bool ok   = Ed25519.verify(msg, n, sig.bytes(), pub.bytes());
//
// Verification is strict (RFC 8032 §5.1.7, bundles-and-plugins.md review
// 12): S must be below the group order L, the public key and R must be
// canonical encodings (y below p) of points not of small order. The field and
// group arithmetic follow TweetNaCl's (public domain): 16 limbs of 16 bits in
// i64s, reduced mod 2^255 - 19.
//
// Signing and publicKey() take the seed as secret:: every step that touches
// it, the expanded key or the nonce is :constantTime (the scalar
// multiplication swaps with masks; the reductions have no data-dependent
// branch), and the working copies are wiped before they return. Verification
// handles only public values (the signature, the public key and the
// message), so it takes a variable-time path of its own: the same field
// without secret locals, and [S]B - [k]A in one double-scalar
// multiplication with width-5 sliding windows.
#import "Foundation.xc"
#import "Sha512.xc"
#import "Memory.xc"

i64 _ed_D[16] = { (i64)0x78a3, (i64)0x1359, (i64)0x4dca, (i64)0x75eb, (i64)0xd8ab, (i64)0x4141, (i64)0x0a4d, (i64)0x0070,
                  (i64)0xe898, (i64)0x7779, (i64)0x4079, (i64)0x8cc7, (i64)0xfe73, (i64)0x2b6f, (i64)0x6cee, (i64)0x5203 };
i64 _ed_D2[16] = { (i64)0xf159, (i64)0x26b2, (i64)0x9b94, (i64)0xebd6, (i64)0xb156, (i64)0x8283, (i64)0x149a, (i64)0x00e0,
                   (i64)0xd130, (i64)0xeef3, (i64)0x80f2, (i64)0x198e, (i64)0xfce7, (i64)0x56df, (i64)0xd9dc, (i64)0x2406 };
i64 _ed_X[16] = { (i64)0xd51a, (i64)0x8f25, (i64)0x2d60, (i64)0xc956, (i64)0xa7b2, (i64)0x9525, (i64)0xc760, (i64)0x692c,
                  (i64)0xdc5c, (i64)0xfdd6, (i64)0xe231, (i64)0xc0a4, (i64)0x53fe, (i64)0xcd6e, (i64)0x36d3, (i64)0x2169 };
i64 _ed_Y[16] = { (i64)0x6658, (i64)0x6666, (i64)0x6666, (i64)0x6666, (i64)0x6666, (i64)0x6666, (i64)0x6666, (i64)0x6666,
                  (i64)0x6666, (i64)0x6666, (i64)0x6666, (i64)0x6666, (i64)0x6666, (i64)0x6666, (i64)0x6666, (i64)0x6666 };
i64 _ed_I[16] = { (i64)0xa0b0, (i64)0x4a0e, (i64)0x1b27, (i64)0xc4ee, (i64)0xe478, (i64)0xad2f, (i64)0x1806, (i64)0x2f43,
                  (i64)0xd7a7, (i64)0x3dfb, (i64)0x0099, (i64)0x2b4d, (i64)0xdf0b, (i64)0x4fc1, (i64)0x2480, (i64)0x2b83 };
// The group order L, little-endian bytes.
i64 _ed_L[32] = { (i64)0xed, (i64)0xd3, (i64)0xf5, (i64)0x5c, (i64)0x1a, (i64)0x63, (i64)0x12, (i64)0x58,
                  (i64)0xd6, (i64)0x9c, (i64)0xf7, (i64)0xa2, (i64)0xde, (i64)0xf9, (i64)0xde, (i64)0x14,
                  (i64)0, (i64)0, (i64)0, (i64)0, (i64)0, (i64)0, (i64)0, (i64)0,
                  (i64)0, (i64)0, (i64)0, (i64)0, (i64)0, (i64)0, (i64)0, (i64)0x10 };

class Ed25519
    {
    // ── the field, mod 2^255 - 19: an element is 16 i64 limbs ────────────
    static void _set(secret: i64* r, secret: i64* a) : constantTime
        {
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            r[i] = a[i];
        }
    static void _zero(secret: i64* r) : constantTime
        {
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            r[i] = (i64)0;
        }
    static void _one(secret: i64* r) : constantTime
        {
        Ed25519._zero(r);
        r[0] = (i64)1;
        }
    // The secret temporaries of _car and _sel are declared outside their
    // loops: a secret local is wiped as its scope ends, and once per call
    // costs less than once per limb.
    static void _car(secret: i64* o) : constantTime
        {
        secret: i64 c = (i64)0;
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            {
            o[i] = o[i] + ((i64)1 << (i64)16);
            c = o[i] >> (i64)16;
            if (i < (u32)15)
                o[i + (u32)1] = o[i + (u32)1] + c - (i64)1;
            else
                o[0] = o[0] + (i64)38 * (c - (i64)1);
            o[i] = o[i] - (c << (i64)16);
            }
        }
    // Swap p and q when b is 1, without a branch on b.
    static void _sel(secret: i64* p, secret: i64* q, secret: i64 b) : constantTime
        {
        secret: i64 c = ~(b - (i64)1);
        secret: i64 t = (i64)0;
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            {
            t = c & (p[i] ^ q[i]);
            p[i] = p[i] ^ t;
            q[i] = q[i] ^ t;
            }
        }
    static void _pack(secret: u8* o, secret: i64* n) : constantTime
        {
        secret: i64 m[16];
        secret: i64 t[16];
        Ed25519._set(&t[0], n);
        Ed25519._car(&t[0]);
        Ed25519._car(&t[0]);
        Ed25519._car(&t[0]);
        for (u32 j = (u32)0; j < (u32)2; j = j + (u32)1)
            {
            m[0] = t[0] - (i64)0xffed;
            for (u32 i = (u32)1; i < (u32)15; i = i + (u32)1)
                {
                m[i] = t[i] - (i64)0xffff - ((m[i - (u32)1] >> (i64)16) & (i64)1);
                m[i - (u32)1] = m[i - (u32)1] & (i64)0xffff;
                }
            m[15] = t[15] - (i64)0x7fff - ((m[14] >> (i64)16) & (i64)1);
            secret: i64 b = (m[15] >> (i64)16) & (i64)1;
            m[14] = m[14] & (i64)0xffff;
            Ed25519._sel(&t[0], &m[0], (i64)1 - b);
            }
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            {
            o[(u32)2 * i] = (u8)(t[i] & (i64)0xff);
            o[(u32)2 * i + (u32)1] = (u8)((t[i] >> (i64)8) & (i64)0xff);
            }
        }
    static bool _neq(i64* a, i64* b)
        {
        u8 c[32];
        u8 d[32];
        Ed25519._pack(&c[0], a);
        Ed25519._pack(&d[0], b);
        u32 diff = (u32)0;
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            diff = diff | (u32)(c[i] ^ d[i]);
        return diff != (u32)0;
        }
    static secret: i64 _par(secret: i64* a) : constantTime
        {
        secret: u8 d[32];
        Ed25519._pack(&d[0], a);
        return (i64)(d[0] & (u8)1);
        }
    static void _unpack(i64* o, u8* n)
        {
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            o[i] = (i64)n[(u32)2 * i] + ((i64)n[(u32)2 * i + (u32)1] << (i64)8);
        o[15] = o[15] & (i64)0x7fff;
        }
    static void _add(secret: i64* o, secret: i64* a, secret: i64* b) : constantTime
        {
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            o[i] = a[i] + b[i];
        }
    static void _sub(secret: i64* o, secret: i64* a, secret: i64* b) : constantTime
        {
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            o[i] = a[i] - b[i];
        }
    static void _mul(secret: i64* o, secret: i64* a, secret: i64* b) : constantTime
        {
        secret: i64 t[31];
        for (u32 i = (u32)0; i < (u32)31; i = i + (u32)1)
            t[i] = (i64)0;
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            for (u32 j = (u32)0; j < (u32)16; j = j + (u32)1)
                t[i + j] = t[i + j] + a[i] * b[j];
        for (u32 i = (u32)0; i < (u32)15; i = i + (u32)1)
            t[i] = t[i] + (i64)38 * t[i + (u32)16];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1)
            o[i] = t[i];
        Ed25519._car(o);
        Ed25519._car(o);
        }
    static void _inv(secret: i64* o, secret: i64* i) : constantTime
        {
        secret: i64 c[16];
        Ed25519._set(&c[0], i);
        for (i32 a = (i32)253; a >= (i32)0; a = a - (i32)1)
            {
            Ed25519._mul(&c[0], &c[0], &c[0]);
            if (a != (i32)2 && a != (i32)4)
                Ed25519._mul(&c[0], &c[0], i);
            }
        Ed25519._set(o, &c[0]);
        }
    // o = i^((p - 5) / 8), for decoding a public point.
    static void _pow2523(i64* o, i64* i)
        {
        i64 c[16];
        for (u32 k = (u32)0; k < (u32)16; k = k + (u32)1) : serial
            c[k] = i[k];
        for (i32 a = (i32)250; a >= (i32)0; a = a - (i32)1) : serial
            {
            Ed25519._vmul(&c[0], &c[0], &c[0]);
            if (a != (i32)1)
                Ed25519._vmul(&c[0], &c[0], i);
            }
        for (u32 k = (u32)0; k < (u32)16; k = k + (u32)1) : serial
            o[k] = c[k];
        }

    // ── the group: a point is four field elements (X, Y, Z, T), 64 limbs ──
    static void _padd(secret: i64* p, secret: i64* q) : constantTime
        {
        secret: i64 a[16];
        secret: i64 b[16];
        secret: i64 c[16];
        secret: i64 d[16];
        i64 t[16];
        secret: i64 e[16];
        secret: i64 f[16];
        secret: i64 g[16];
        secret: i64 h[16];
        Ed25519._sub(&a[0], p + (u32)16, p);
        Ed25519._sub(&t[0], q + (u32)16, q);
        Ed25519._mul(&a[0], &a[0], &t[0]);
        Ed25519._add(&b[0], p, p + (u32)16);
        Ed25519._add(&t[0], q, q + (u32)16);
        Ed25519._mul(&b[0], &b[0], &t[0]);
        Ed25519._mul(&c[0], p + (u32)48, q + (u32)48);
        Ed25519._mul(&c[0], &c[0], &_ed_D2[0]);
        Ed25519._mul(&d[0], p + (u32)32, q + (u32)32);
        Ed25519._add(&d[0], &d[0], &d[0]);
        Ed25519._sub(&e[0], &b[0], &a[0]);
        Ed25519._sub(&f[0], &d[0], &c[0]);
        Ed25519._add(&g[0], &d[0], &c[0]);
        Ed25519._add(&h[0], &b[0], &a[0]);
        Ed25519._mul(p, &e[0], &f[0]);
        Ed25519._mul(p + (u32)16, &h[0], &g[0]);
        Ed25519._mul(p + (u32)32, &g[0], &f[0]);
        Ed25519._mul(p + (u32)48, &e[0], &h[0]);
        }
    static void _cswap(secret: i64* p, secret: i64* q, secret: i64 b) : constantTime
        {
        for (u32 i = (u32)0; i < (u32)4; i = i + (u32)1)
            Ed25519._sel(p + i * (u32)16, q + i * (u32)16, b);
        }
    static void _ppack(u8* r, secret: i64* p) : constantTime
        {
        secret: i64 tx[16];
        secret: i64 ty[16];
        secret: i64 zi[16];
        Ed25519._inv(&zi[0], p + (u32)32);
        Ed25519._mul(&tx[0], p, &zi[0]);
        Ed25519._mul(&ty[0], p + (u32)16, &zi[0]);
        Ed25519._pack(r, &ty[0]);
        // The encoded point is public.
        r[31] = r[31] ^ (u8)declassify(Ed25519._par(&tx[0]) << (i64)7);
        }
    static void _identity(secret: i64* p) : constantTime
        {
        Ed25519._zero(p);
        Ed25519._one(p + (u32)16);
        Ed25519._one(p + (u32)32);
        Ed25519._zero(p + (u32)48);
        }
    // p = s * q (s: 32 little-endian bytes); q is consumed.
    static void _smul(secret: i64* p, secret: i64* q, secret: u8* s) : constantTime
        {
        Ed25519._identity(p);
        for (i32 i = (i32)255; i >= (i32)0; i = i - (i32)1)
            {
            secret: i64 b = (i64)((s[(u32)i / (u32)8] >> (u8)((u32)i & (u32)7)) & (u8)1);
            Ed25519._cswap(p, q, b);
            Ed25519._padd(q, p);
            Ed25519._padd(p, p);
            Ed25519._cswap(p, q, b);
            }
        }
    static void _sbase(secret: i64* p, secret: u8* s) : constantTime
        {
        secret: i64 q[64];
        Ed25519._set(&q[0], &_ed_X[0]);
        Ed25519._set(&q[16], &_ed_Y[0]);
        Ed25519._one(&q[32]);
        Ed25519._mul(&q[48], &_ed_X[0], &_ed_Y[0]);
        Ed25519._smul(p, &q[0], s);
        }

    // ── scalars mod L ─────────────────────────────────────────────────────
    static void _modL(secret: u8* r, secret: i64* x) : constantTime
        {
        for (i32 i = (i32)63; i >= (i32)32; i = i - (i32)1)
            {
            secret: i64 carry = (i64)0;
            i32 j = i - (i32)32;
            while (j < i - (i32)12)
                {
                x[j] = x[j] + carry - (i64)16 * x[i] * _ed_L[j - (i - (i32)32)];
                carry = (x[j] + (i64)128) >> (i64)8;
                x[j] = x[j] - (carry << (i64)8);
                j = j + (i32)1;
                }
            x[j] = x[j] + carry;
            x[i] = (i64)0;
            }
        secret: i64 carry = (i64)0;
        for (u32 j = (u32)0; j < (u32)32; j = j + (u32)1)
            {
            x[j] = x[j] + carry - (x[31] >> (i64)4) * _ed_L[j];
            carry = x[j] >> (i64)8;
            x[j] = x[j] & (i64)255;
            }
        for (u32 j = (u32)0; j < (u32)32; j = j + (u32)1)
            x[j] = x[j] - carry * _ed_L[j];
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            {
            x[i + (u32)1] = x[i + (u32)1] + (x[i] >> (i64)8);
            r[i] = (u8)(x[i] & (i64)255);
            }
        }
    // A 64-byte hash reduced mod L, in place (into its first 32 bytes).
    static void _reduce(secret: u8* r) : constantTime
        {
        secret: i64 x[64];
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
            {
            x[i] = (i64)r[i];
            r[i] = (u8)0;
            }
        Ed25519._modL(r, &x[0]);
        }
    // Whether the 32-byte little-endian scalar is below L (canonical S).
    static bool _belowL(u8* s)
        {
        for (i32 i = (i32)31; i >= (i32)0; i = i - (i32)1)
            {
            if ((i64)s[i] < _ed_L[i])
                return true;
            if ((i64)s[i] > _ed_L[i])
                return false;
            }
        return false;
        }
    // Whether a 32-byte point encoding has y below p = 2^255 - 19 (canonical).
    static bool _canonicalY(u8* e)
        {
        if ((e[31] & (u8)0x7f) != (u8)0x7f)
            return true;
        for (u32 i = (u32)30; i >= (u32)1; i = i - (u32)1)
            if (e[i] != (u8)0xff)
                return true;
        return e[0] < (u8)0xed;
        }

    // ── public-data arithmetic, for verification ─────────────────────────
    // The same field and group as above, for public values only: no secret
    // locals (so no wipes and no frame scrub), not :constantTime (so the
    // optimiser inlines them), loops kept serial (a 16-limb loop is far
    // too small for a par block), and a double-scalar multiplication with
    // sliding windows in place of two ladders. Never pass a secret here.
    static void _vadd(i64* o, i64* a, i64* b)
        {
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            o[i] = a[i] + b[i];
        }
    static void _vsub(i64* o, i64* a, i64* b)
        {
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            o[i] = a[i] - b[i];
        }
    static void _vcar(i64* o)
        {
        for (u32 i = (u32)0; i < (u32)15; i = i + (u32)1) : serial
            {
            i64 c = o[i] >> (i64)16;
            o[i + (u32)1] = o[i + (u32)1] + c;
            o[i] = o[i] - (c << (i64)16);
            }
        i64 c = o[15] >> (i64)16;
        o[0] = o[0] + (i64)38 * c;
        o[15] = o[15] - (c << (i64)16);
        }
    static void _vmul(i64* o, i64* a, i64* b)
        {
        i64 t[31];
        for (u32 i = (u32)0; i < (u32)31; i = i + (u32)1) : serial
            t[i] = (i64)0;
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            {
            i64 ai = a[i];
            for (u32 j = (u32)0; j < (u32)16; j = j + (u32)1) : serial
                t[i + j] = t[i + j] + ai * b[j];
            }
        for (u32 i = (u32)0; i < (u32)15; i = i + (u32)1) : serial
            o[i] = t[i] + (i64)38 * t[i + (u32)16];
        o[15] = t[15];
        Ed25519._vcar(o);
        Ed25519._vcar(o);
        }
    // o = i^(p - 2), the inverse of i (0 for 0).
    static void _vinv(i64* o, i64* i)
        {
        i64 c[16];
        for (u32 k = (u32)0; k < (u32)16; k = k + (u32)1) : serial
            c[k] = i[k];
        for (i32 a = (i32)253; a >= (i32)0; a = a - (i32)1) : serial
            {
            Ed25519._vmul(&c[0], &c[0], &c[0]);
            if (a != (i32)2 && a != (i32)4)
                Ed25519._vmul(&c[0], &c[0], i);
            }
        for (u32 k = (u32)0; k < (u32)16; k = k + (u32)1) : serial
            o[k] = c[k];
        }
    // The canonical 32 bytes of a field element.
    static void _vpack(u8* o, i64* n)
        {
        i64 m[16];
        i64 t[16];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            t[i] = n[i];
        Ed25519._vcar(&t[0]);
        Ed25519._vcar(&t[0]);
        Ed25519._vcar(&t[0]);
        for (u32 j = (u32)0; j < (u32)2; j = j + (u32)1) : serial
            {
            m[0] = t[0] - (i64)0xffed;
            for (u32 i = (u32)1; i < (u32)15; i = i + (u32)1) : serial
                {
                m[i] = t[i] - (i64)0xffff - ((m[i - (u32)1] >> (i64)16) & (i64)1);
                m[i - (u32)1] = m[i - (u32)1] & (i64)0xffff;
                }
            m[15] = t[15] - (i64)0x7fff - ((m[14] >> (i64)16) & (i64)1);
            m[14] = m[14] & (i64)0xffff;
            // No borrow out of the top: t was at least p, so take t - p.
            if (((m[15] >> (i64)16) & (i64)1) == (i64)0)
                for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
                    t[i] = m[i];
            }
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            {
            o[(u32)2 * i] = (u8)(t[i] & (i64)0xff);
            o[(u32)2 * i + (u32)1] = (u8)((t[i] >> (i64)8) & (i64)0xff);
            }
        }
    static bool _vneq(i64* a, i64* b)
        {
        u8 c[32];
        u8 d[32];
        Ed25519._vpack(&c[0], a);
        Ed25519._vpack(&d[0], b);
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1) : serial
            if (c[i] != d[i])
                return true;
        return false;
        }
    // The low bit of the canonical form.
    static i64 _vpar(i64* a)
        {
        u8 d[32];
        Ed25519._vpack(&d[0], a);
        return (i64)(d[0] & (u8)1);
        }
    // p += q, TweetNaCl's unified addition (it also doubles).
    static void _vpadd(i64* p, i64* q)
        {
        i64 a[16];
        i64 b[16];
        i64 c[16];
        i64 d[16];
        i64 t[16];
        i64 e[16];
        i64 f[16];
        i64 g[16];
        i64 h[16];
        Ed25519._vsub(&a[0], p + (u32)16, p);
        Ed25519._vsub(&t[0], q + (u32)16, q);
        Ed25519._vmul(&a[0], &a[0], &t[0]);
        Ed25519._vadd(&b[0], p, p + (u32)16);
        Ed25519._vadd(&t[0], q, q + (u32)16);
        Ed25519._vmul(&b[0], &b[0], &t[0]);
        Ed25519._vmul(&c[0], p + (u32)48, q + (u32)48);
        Ed25519._vmul(&c[0], &c[0], &_ed_D2[0]);
        Ed25519._vmul(&d[0], p + (u32)32, q + (u32)32);
        Ed25519._vadd(&d[0], &d[0], &d[0]);
        Ed25519._vsub(&e[0], &b[0], &a[0]);
        Ed25519._vsub(&f[0], &d[0], &c[0]);
        Ed25519._vadd(&g[0], &d[0], &c[0]);
        Ed25519._vadd(&h[0], &b[0], &a[0]);
        Ed25519._vmul(p, &e[0], &f[0]);
        Ed25519._vmul(p + (u32)16, &h[0], &g[0]);
        Ed25519._vmul(p + (u32)32, &g[0], &f[0]);
        Ed25519._vmul(p + (u32)48, &e[0], &h[0]);
        }
    // p = 2p: dbl-2008-hwcd for a = -1 (4 squarings, 4 multiplications).
    static void _vdbl(i64* p)
        {
        i64 a[16];
        i64 b[16];
        i64 c[16];
        i64 e[16];
        i64 f[16];
        i64 g[16];
        i64 h[16];
        Ed25519._vmul(&a[0], p, p);                          // A = X^2
        Ed25519._vmul(&b[0], p + (u32)16, p + (u32)16);      // B = Y^2
        Ed25519._vmul(&c[0], p + (u32)32, p + (u32)32);
        Ed25519._vadd(&c[0], &c[0], &c[0]);                  // C = 2 Z^2
        Ed25519._vadd(&e[0], p, p + (u32)16);
        Ed25519._vmul(&e[0], &e[0], &e[0]);
        Ed25519._vsub(&e[0], &e[0], &a[0]);
        Ed25519._vsub(&e[0], &e[0], &b[0]);                  // E = (X + Y)^2 - A - B
        Ed25519._vsub(&g[0], &b[0], &a[0]);                  // G = B - A
        Ed25519._vsub(&f[0], &g[0], &c[0]);                  // F = G - C
        Ed25519._vadd(&h[0], &a[0], &b[0]);
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            h[i] = -h[i];                                    // H = -A - B
        Ed25519._vmul(p, &e[0], &f[0]);
        Ed25519._vmul(p + (u32)16, &g[0], &h[0]);
        Ed25519._vmul(p + (u32)32, &f[0], &g[0]);
        Ed25519._vmul(p + (u32)48, &e[0], &h[0]);
        }
    // p = -p (negate X and T).
    static void _vneg(i64* p)
        {
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            {
            p[i] = -p[i];
            p[(u32)48 + i] = -p[(u32)48 + i];
            }
        }
    static void _vppack(u8* r, i64* p)
        {
        i64 tx[16];
        i64 ty[16];
        i64 zi[16];
        Ed25519._vinv(&zi[0], p + (u32)32);
        Ed25519._vmul(&tx[0], p, &zi[0]);
        Ed25519._vmul(&ty[0], p + (u32)16, &zi[0]);
        Ed25519._vpack(r, &ty[0]);
        r[31] = r[31] ^ (u8)(Ed25519._vpar(&tx[0]) << (i64)7);
        }
    // The width-5 sliding-window form of a 32-byte scalar below 2^255:
    // 256 digits, each 0 or odd in -15..15, sum of r[i] 2^i = s.
    static void _slide(i32* r, u8* s)
        {
        for (u32 i = (u32)0; i < (u32)256; i = i + (u32)1) : serial
            r[i] = (i32)((s[i >> (u32)3] >> (u8)(i & (u32)7)) & (u8)1);
        for (u32 i = (u32)0; i < (u32)256; i = i + (u32)1) : serial
            {
            if (r[i] == (i32)0)
                continue;
            for (u32 b = (u32)1; b <= (u32)6 && i + b < (u32)256; b = b + (u32)1) : serial
                {
                if (r[i + b] == (i32)0)
                    continue;
                i32 v = r[i + b] << (i32)b;
                if (r[i] + v <= (i32)15)
                    {
                    r[i] = r[i] + v;
                    r[i + b] = (i32)0;
                    }
                else if (r[i] - v >= (i32)-15)
                    {
                    r[i] = r[i] - v;
                    for (u32 k = i + b; k < (u32)256; k = k + (u32)1) : serial
                        {
                        if (r[k] == (i32)0)
                            {
                            r[k] = (i32)1;
                            break;
                            }
                        r[k] = (i32)0;
                        }
                    }
                else
                    break;
                }
            }
        }
    // The odd multiples P, 3P, ..., 15P into tab (8 points of 64 limbs).
    static void _oddMultiples(i64* tab, i64* p)
        {
        i64 p2[64];
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) : serial
            {
            tab[i] = p[i];
            p2[i] = p[i];
            }
        Ed25519._vdbl(&p2[0]);
        for (u32 k = (u32)1; k < (u32)8; k = k + (u32)1) : serial
            {
            i64* dst = tab + k * (u32)64;
            i64* src = tab + (k - (u32)1) * (u32)64;
            for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) : serial
                dst[i] = src[i];
            Ed25519._vpadd(dst, &p2[0]);
            }
        }
    // r += d * P for a window digit d, from P's odd multiples.
    static void _vaddDigit(i64* r, i64* tab, i32 d)
        {
        if (d == (i32)0)
            return;
        i64 t[64];
        i64* src = tab + (u32)((d > (i32)0 ? d : -d) >> (i32)1) * (u32)64;
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) : serial
            t[i] = src[i];
        if (d < (i32)0)
            Ed25519._vneg(&t[0]);
        Ed25519._vpadd(r, &t[0]);
        }
    // out = a P + b Q (Straus-Shamir with width-5 sliding windows), for
    // public scalars a and b below 2^255 and public points. Variable time.
    static void _vdsm(i64* out, u8* a, i64* p, u8* b, i64* q)
        {
        i32 as[256];
        i32 bs[256];
        Ed25519._slide(&as[0], a);
        Ed25519._slide(&bs[0], b);
        i64 pt[512];
        i64 qt[512];
        Ed25519._oddMultiples(&pt[0], p);
        Ed25519._oddMultiples(&qt[0], q);
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) : serial
            out[i] = (i64)0;
        out[16] = (i64)1;
        out[32] = (i64)1;
        i32 top = (i32)255;
        while (top >= (i32)0 && as[top] == (i32)0 && bs[top] == (i32)0) : serial
            top = top - (i32)1;
        for (i32 i = top; i >= (i32)0; i = i - (i32)1) : serial
            {
            Ed25519._vdbl(out);
            Ed25519._vaddDigit(out, &pt[0], as[i]);
            Ed25519._vaddDigit(out, &qt[0], bs[i]);
            }
        }
    // The base point B.
    static void _vbase(i64* p)
        {
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            {
            p[i] = _ed_X[i];
            p[(u32)16 + i] = _ed_Y[i];
            p[(u32)32 + i] = (i64)0;
            }
        p[32] = (i64)1;
        Ed25519._vmul(p + (u32)48, &_ed_X[0], &_ed_Y[0]);
        }

    // The point -A for an encoding (r = -A), false when it is not a point.
    static bool _unpackNeg(i64* r, u8* p)
        {
        i64 t[16];
        i64 chk[16];
        i64 num[16];
        i64 den[16];
        i64 den2[16];
        i64 den4[16];
        i64 den6[16];
        i64 zero[16];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            {
            zero[i] = (i64)0;
            r[(u32)32 + i] = (i64)0;
            }
        r[32] = (i64)1;
        Ed25519._unpack(r + (u32)16, p);
        Ed25519._vmul(&num[0], r + (u32)16, r + (u32)16);
        Ed25519._vmul(&den[0], &num[0], &_ed_D[0]);
        Ed25519._vsub(&num[0], &num[0], r + (u32)32);
        Ed25519._vadd(&den[0], r + (u32)32, &den[0]);
        Ed25519._vmul(&den2[0], &den[0], &den[0]);
        Ed25519._vmul(&den4[0], &den2[0], &den2[0]);
        Ed25519._vmul(&den6[0], &den4[0], &den2[0]);
        Ed25519._vmul(&t[0], &den6[0], &num[0]);
        Ed25519._vmul(&t[0], &t[0], &den[0]);
        Ed25519._pow2523(&t[0], &t[0]);
        Ed25519._vmul(&t[0], &t[0], &num[0]);
        Ed25519._vmul(&t[0], &t[0], &den[0]);
        Ed25519._vmul(&t[0], &t[0], &den[0]);
        Ed25519._vmul(r, &t[0], &den[0]);
        Ed25519._vmul(&chk[0], r, r);
        Ed25519._vmul(&chk[0], &chk[0], &den[0]);
        if (Ed25519._vneq(&chk[0], &num[0]))
            Ed25519._vmul(r, r, &_ed_I[0]);
        Ed25519._vmul(&chk[0], r, r);
        Ed25519._vmul(&chk[0], &chk[0], &den[0]);
        if (Ed25519._vneq(&chk[0], &num[0]))
            return false;
        if (Ed25519._vpar(r) == (i64)(p[31] >> (u8)7))
            Ed25519._vsub(r, &zero[0], r);
        Ed25519._vmul(r + (u32)48, r, r + (u32)16);
        return true;
        }
    // Whether the point (any sign) has small order: 8P is the identity.
    static bool _smallOrder(i64* p)
        {
        i64 q[64];
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) : serial
            q[i] = p[i];
        Ed25519._vdbl(&q[0]);
        Ed25519._vdbl(&q[0]);
        Ed25519._vdbl(&q[0]);
        // The identity has X = 0 and Y = Z.
        i64 zero[16];
        for (u32 i = (u32)0; i < (u32)16; i = i + (u32)1) : serial
            zero[i] = (i64)0;
        return !Ed25519._vneq(&q[0], &zero[0]) && !Ed25519._vneq(&q[16], &q[32]);
        }

    // ── the API ───────────────────────────────────────────────────────────
    // The 64-byte expanded secret: SHA-512 of the seed, clamped.
    static void _expand(secret: u8* d, secret: u8* seed) : constantTime
        {
        Sha512.into(d, seed, (u32)32);
        d[0] = d[0] & (u8)248;
        d[31] = d[31] & (u8)127;
        d[31] = d[31] | (u8)64;
        }

    // The public key (32 bytes) of a 32-byte seed.
    static Data* publicKey(secret: u8* seed)
        {
        secret: u8 d[64];
        secret: i64 p[64];
        Ed25519._expand(&d[0], seed);
        Ed25519._sbase(&p[0], &d[0]);
        Data* pk = Data.withLength((u32)32);
        Ed25519._ppack(pk.bytes(), &p[0]);
        Memory.wipe((pointer)&d[0], (u64)64);
        Memory.wipe((pointer)&p[0], (u64)512);
        return pk;
        }

    // The signature (64 bytes) of n bytes of msg with a 32-byte seed.
    static Data* sign(u8* msg, u32 n, secret: u8* seed)
        {
        secret: u8 d[64];
        secret: u8 r[64];
        u8 h[64];
        secret: i64 p[64];
        secret: i64 x[64];
        Ed25519._expand(&d[0], seed);
        Data* pk = Ed25519.publicKey(seed);
        // r = H(prefix || M) mod L. The buffer holds the secret prefix until
        // R || A overwrites it.
        secret: u8* b = new u8[n + (u32)64];
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1) : serial
            b[(u32)32 + i] = d[(u32)32 + i];
        for (u32 i = (u32)0; i < n; i = i + (u32)1) : serial
            b[(u32)64 + i] = msg[i];
        Sha512.into(&r[0], b + (u32)32, n + (u32)32);
        Ed25519._reduce(&r[0]);
        Data* sig = Data.withLength((u32)64);
        u8* s = sig.bytes();
        Ed25519._sbase(&p[0], &r[0]);
        Ed25519._ppack(s, &p[0]);
        // k = H(R || A || M) mod L
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1) : serial
            {
            b[i] = s[i];
            b[(u32)32 + i] = pk.bytes()[i];
            }
        Sha512.into(&h[0], b, n + (u32)64);
        Ed25519._reduce(&h[0]);
        // S = r + k * a mod L
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) : serial
            x[i] = (i64)0;
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1) : serial
            x[i] = (i64)r[i];
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1) : serial
            for (u32 j = (u32)0; j < (u32)32; j = j + (u32)1) : serial
                x[i + j] = x[i + j] + (i64)h[i] * (i64)d[j];
        Ed25519._modL(s + (u32)32, &x[0]);
        Memory.wipe((pointer)&d[0], (u64)64);
        Memory.wipe((pointer)&r[0], (u64)64);
        Memory.wipe((pointer)&p[0], (u64)512);
        Memory.wipe((pointer)&x[0], (u64)512);
        Memory.wipe((pointer)b, (u64)(n + (u32)64));
        delete b;
        return sig;
        }

    // Whether sig (64 bytes) is a valid signature of n bytes of msg under the
    // 32-byte public key: strict, as the header says.
    static bool verify(u8* msg, u32 n, u8* sig, u8* pub)
        {
        if (!Ed25519._belowL(sig + (u32)32))
            return false;
        if (!Ed25519._canonicalY(pub) || !Ed25519._canonicalY(sig))
            return false;
        i64 q[64];
        i64 p[64];
        i64 rr[64];
        if (!Ed25519._unpackNeg(&q[0], pub) || Ed25519._smallOrder(&q[0]))
            return false;
        if (!Ed25519._unpackNeg(&rr[0], sig) || Ed25519._smallOrder(&rr[0]))
            return false;
        u8 h[64];
        Data* buf = Data.withLength(n + (u32)64);
        u8* b = buf.bytes();
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1) : serial
            {
            b[i] = sig[i];
            b[(u32)32 + i] = pub[i];
            }
        for (u32 i = (u32)0; i < n; i = i + (u32)1) : serial
            b[(u32)64 + i] = msg[i];
        Sha512.into(&h[0], b, n + (u32)64);
        Ed25519._reduce(&h[0]);
        // [S]B + [k](-A), packed, must be R.
        i64 base[64];
        Ed25519._vbase(&base[0]);
        Ed25519._vdsm(&p[0], sig + (u32)32, &base[0], &h[0], &q[0]);
        u8 t[32];
        Ed25519._vppack(&t[0], &p[0]);
        u32 diff = (u32)0;
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1) : serial
            diff = diff | (u32)(t[i] ^ sig[i]);
        return diff == (u32)0;
        }

    // ── point and scalar helpers for ECVRF (EcVrf.xc) ─────────────────────
    // A point is four field elements (X, Y, Z, T) in an i64[64], as above.

    // Decode a 32-byte point encoding strictly, as RFC 8032 §5.1.3: the
    // encoding must be the canonical one (y below p, x = 0 with the sign
    // bit set rejected) and lie on the curve. True and the point when it
    // does. Public data only: this branches on the encoding.
    static bool decodePoint(i64* p, u8* enc)
        {
        if (!Ed25519._unpackNeg(p, enc))
            return false;
        // _unpackNeg gives -A; negate X and T to get A.
        i64 zero[16];
        Ed25519._zero(&zero[0]);
        Ed25519._sub(p, &zero[0], p);
        Ed25519._sub(p + (u32)48, &zero[0], p + (u32)48);
        u8 canon[32];
        Ed25519._ppack(&canon[0], p);
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            if (canon[i] != enc[i])
                return false;
        return true;
        }

    // The canonical 32-byte encoding of a point.
    static void encodePoint(u8* out, secret: i64* p) : constantTime
        {
        Ed25519._ppack(out, p);
        }

    // p += q.
    static void pointAdd(secret: i64* p, secret: i64* q) : constantTime
        {
        Ed25519._padd(p, q);
        }

    // p = -p (negate X and T).
    static void pointNegate(secret: i64* p) : constantTime
        {
        secret: i64 zero[16];
        Ed25519._zero(&zero[0]);
        Ed25519._sub(p, &zero[0], p);
        Ed25519._sub(p + (u32)48, &zero[0], p + (u32)48);
        Memory.wipe((pointer)&zero[0], (u64)128);
        }

    // out = s * point, leaving point as it was. s is a 32-byte scalar.
    static void pointMul(secret: i64* out, secret: i64* point, secret: u8* s) : constantTime
        {
        secret: i64 q[64];
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
            q[i] = point[i];
        Ed25519._smul(out, &q[0], s);
        Memory.wipe((pointer)&q[0], (u64)512);
        }

    // out = s * B, the base point multiplied by a 32-byte scalar.
    static void scalarBase(secret: i64* out, secret: u8* s) : constantTime
        {
        Ed25519._sbase(out, s);
        }

    // The point (v, w) in extended coordinates: X = v, Y = w, Z = 1,
    // T = v * w.
    static void pointFromAffine(secret: i64* p, secret: i64* v, secret: i64* w) : constantTime
        {
        Ed25519._set(p, v);
        Ed25519._set(p + (u32)16, w);
        Ed25519._one(p + (u32)32);
        Ed25519._mul(p + (u32)48, v, w);
        }

    // Whether the point has small order: 8p is the identity.
    static bool pointSmallOrder(i64* p)
        {
        return Ed25519._smallOrder(p);
        }

    // Reduce a 64-byte little-endian integer mod L, in place: the first 32
    // bytes of r become the scalar, the rest zero.
    static void scalarReduce(secret: u8* r) : constantTime
        {
        Ed25519._reduce(r);
        }

    // Reduce the 64-limb little-endian integer x mod L into out (32 bytes).
    static void scalarModL(secret: u8* out, secret: i64* x) : constantTime
        {
        Ed25519._modL(out, x);
        }

    // Public points and scalars only, in variable time (verification):
    // out = a p + b q, for 32-byte scalars a and b below 2^255.
    static void pointDoubleScalarPublic(i64* out, u8* a, i64* p, u8* b, i64* q)
        {
        Ed25519._vdsm(out, a, p, b, q);
        }

    // The base point B, for pointDoubleScalarPublic.
    static void basePoint(i64* p)
        {
        Ed25519._vbase(p);
        }

    // out = 8 p, for a public point.
    static void pointTimesCofactorPublic(i64* out, i64* p)
        {
        for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1) : serial
            out[i] = p[i];
        Ed25519._vdbl(out);
        Ed25519._vdbl(out);
        Ed25519._vdbl(out);
        }

    // The canonical 32-byte encoding of a public point, in variable time.
    static void encodePointPublic(u8* out, i64* p)
        {
        Ed25519._vppack(out, p);
        }

    // Whether the 32-byte little-endian scalar is below L.
    static bool scalarBelowL(u8* s)
        {
        return Ed25519._belowL(s);
        }
    }
