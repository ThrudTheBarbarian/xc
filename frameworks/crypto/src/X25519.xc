// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// X25519.xc — Diffie-Hellman on Curve25519 (RFC 7748 §5): a Montgomery
// ladder over Field25519, swapping with a mask at every step and never
// branching on a scalar bit. The key types in Keys.xc are the API most code
// wants; these are the raw functions on 32-byte strings.
//
//     X25519.scalarMult(out, scalar, point);   // all 32 bytes
//     X25519.base(out, scalar);                 // scalar * 9, the public key
#import "Foundation.xc"
#import "Field25519.xc"

class X25519
    {
    // out = scalar * point (u-coordinates, 32 bytes each). The scalar is
    // clamped as RFC 7748 §5 decodes it.
    static void scalarMult(secret: u8* out, secret: u8* scalar, u8* point) : constantTime
        {
        secret: u8 z[32];
        secret: i64 x[16];
        secret: i64 a[16];
        secret: i64 b[16];
        secret: i64 c[16];
        secret: i64 d[16];
        secret: i64 e[16];
        secret: i64 f[16];
        secret: i64 k[16];
        for (i32 i = 0; i < 31; i++)
            z[i] = scalar[i];
        z[31] = (scalar[31] & 127) | 64;
        z[0] = z[0] & 248;
        Field25519.unpack(&x[0], point);
        Field25519.set(&b[0], &x[0]);
        Field25519.setSmall(&a[0], 1);
        Field25519.setSmall(&c[0], 0);
        Field25519.setSmall(&d[0], 1);
        Field25519.setSmall(&k[0], (i64)0xDB41);
        k[1] = 1;                                  // 121665
        for (i32 i = 254; i >= 0; i--)
            {
            secret: i64 r = (i64)((z[i >> 3] >> (u8)(i & 7)) & 1);
            Field25519.swap(&a[0], &b[0], r);
            Field25519.swap(&c[0], &d[0], r);
            Field25519.add(&e[0], &a[0], &c[0]);
            Field25519.sub(&a[0], &a[0], &c[0]);
            Field25519.add(&c[0], &b[0], &d[0]);
            Field25519.sub(&b[0], &b[0], &d[0]);
            Field25519.square(&d[0], &e[0]);
            Field25519.square(&f[0], &a[0]);
            Field25519.mul(&a[0], &c[0], &a[0]);
            Field25519.mul(&c[0], &b[0], &e[0]);
            Field25519.add(&e[0], &a[0], &c[0]);
            Field25519.sub(&a[0], &a[0], &c[0]);
            Field25519.square(&b[0], &a[0]);
            Field25519.sub(&c[0], &d[0], &f[0]);
            Field25519.mul(&a[0], &c[0], &k[0]);
            Field25519.add(&a[0], &a[0], &d[0]);
            Field25519.mul(&c[0], &c[0], &a[0]);
            Field25519.mul(&a[0], &d[0], &f[0]);
            Field25519.mul(&d[0], &b[0], &x[0]);
            Field25519.square(&b[0], &e[0]);
            Field25519.swap(&a[0], &b[0], r);
            Field25519.swap(&c[0], &d[0], r);
            }
        Field25519.invert(&c[0], &c[0]);
        Field25519.mul(&a[0], &a[0], &c[0]);
        Field25519.pack(out, &a[0]);
        }

    // The public key of a 32-byte private scalar: scalar * 9.
    static void base(u8* out, secret: u8* scalar) : constantTime
        {
        u8 nine[32];
        for (i32 i = 0; i < 32; i++)
            nine[i] = 0;
        nine[0] = 9;
        X25519.scalarMult(out, scalar, &nine[0]);
        }

    // Whether 32 bytes are all zero, read in constant time: the result of a
    // low-order peer point, which a shared secret must not be (RFC 7748 §6.1).
    static bool isZero(u8* p) : constantTime
        {
        u32 acc = 0;
        for (i32 i = 0; i < 32; i++)
            acc = acc | (u32)p[i];
        return declassify(acc) == 0;
        }
    }
