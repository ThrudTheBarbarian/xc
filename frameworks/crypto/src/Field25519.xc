// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// Field25519.xc — arithmetic modulo p = 2^255 - 19, the field of X25519 and
// Ed25519. An element is 16 limbs of 16 bits held in i64s, as in TweetNaCl
// (public domain), whose shape this follows: carries are arithmetic, the
// final reduction and the conditional swap are masks, and nothing branches on
// or indexes by a limb, so every function is :constantTime.
//
// The callers pass pointers to i64[16] arrays; results may alias inputs.
#import "Foundation.xc"

class Field25519
    {
    // Carry each limb's excess into the next; the top limb's wraps as 38*c,
    // since 2^256 = 38 (mod p).
    static void carry(secret: i64* o) : constantTime
        {
        for (i32 i = 0; i < 16; i++)
            {
            o[i] = o[i] + ((i64)1 << 16);
            secret: i64 c = o[i] >> 16;
            i32 nx = i < 15 ? i + 1 : 0;
            i64 k = i == 15 ? (i64)38 : (i64)1;
            o[nx] = o[nx] + (c - 1) * k;
            o[i] = o[i] - (c << 16);
            }
        }

    // Swap p and q when b is 1, keep them when b is 0: a mask, not a branch.
    static void swap(secret: i64* p, secret: i64* q, secret: i64 b) : constantTime
        {
        secret: i64 c = ~(b - 1);
        for (i32 i = 0; i < 16; i++)
            {
            secret: i64 t = c & (p[i] ^ q[i]);
            p[i] = p[i] ^ t;
            q[i] = q[i] ^ t;
            }
        }

    static void set(secret: i64* o, secret: i64* a) : constantTime
        {
        for (i32 i = 0; i < 16; i++)
            o[i] = a[i];
        }

    static void setSmall(secret: i64* o, i64 v) : constantTime
        {
        for (i32 i = 0; i < 16; i++)
            o[i] = 0;
        o[0] = v;
        }

    // The canonical 32-byte little-endian encoding (fully reduced).
    static void pack(secret: u8* o, secret: i64* n) : constantTime
        {
        secret: i64 t[16];
        secret: i64 m[16];
        for (i32 i = 0; i < 16; i++)
            t[i] = n[i];
        Field25519.carry(&t[0]);
        Field25519.carry(&t[0]);
        Field25519.carry(&t[0]);
        for (i32 j = 0; j < 2; j++)
            {
            m[0] = t[0] - (i64)0xffed;
            for (i32 i = 1; i < 15; i++)
                {
                m[i] = t[i] - (i64)0xffff - ((m[i - 1] >> 16) & 1);
                m[i - 1] = m[i - 1] & (i64)0xffff;
                }
            m[15] = t[15] - (i64)0x7fff - ((m[14] >> 16) & 1);
            secret: i64 b = (m[15] >> 16) & 1;
            m[14] = m[14] & (i64)0xffff;
            Field25519.swap(&t[0], &m[0], 1 - b);
            }
        for (i32 i = 0; i < 16; i++)
            {
            o[2 * i] = (u8)(t[i] & (i64)0xff);
            o[2 * i + 1] = (u8)(t[i] >> 8);
            }
        }

    // From 32 little-endian bytes, the top bit ignored.
    static void unpack(secret: i64* o, secret: u8* n) : constantTime
        {
        for (i32 i = 0; i < 16; i++)
            o[i] = (i64)n[2 * i] + ((i64)n[2 * i + 1] << 8);
        o[15] = o[15] & (i64)0x7fff;
        }

    static void add(secret: i64* o, secret: i64* a, secret: i64* b) : constantTime
        {
        for (i32 i = 0; i < 16; i++)
            o[i] = a[i] + b[i];
        }

    static void sub(secret: i64* o, secret: i64* a, secret: i64* b) : constantTime
        {
        for (i32 i = 0; i < 16; i++)
            o[i] = a[i] - b[i];
        }

    static void mul(secret: i64* o, secret: i64* a, secret: i64* b) : constantTime
        {
        secret: i64 t[31];
        for (i32 i = 0; i < 31; i++)
            t[i] = 0;
        for (i32 i = 0; i < 16; i++)
            for (i32 j = 0; j < 16; j++)
                t[i + j] = t[i + j] + a[i] * b[j];
        for (i32 i = 0; i < 15; i++)
            t[i] = t[i] + 38 * t[i + 16];
        for (i32 i = 0; i < 16; i++)
            o[i] = t[i];
        Field25519.carry(o);
        Field25519.carry(o);
        }

    static void square(secret: i64* o, secret: i64* a) : constantTime
        {
        Field25519.mul(o, a, a);
        }

    // a^(p-2) = 1/a: the exponent is public, so its branch is on a constant.
    static void invert(secret: i64* o, secret: i64* a) : constantTime
        {
        secret: i64 c[16];
        for (i32 i = 0; i < 16; i++)
            c[i] = a[i];
        for (i32 k = 253; k >= 0; k--)
            {
            Field25519.square(&c[0], &c[0]);
            if (k != 2 && k != 4)
                Field25519.mul(&c[0], &c[0], a);
            }
        for (i32 i = 0; i < 16; i++)
            o[i] = c[i];
        }
    }
