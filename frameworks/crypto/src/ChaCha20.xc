// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// ChaCha20.xc — the ChaCha20 stream cipher (RFC 8439 §2.3–2.4) and HChaCha20
// (draft-irtf-cfrg-xchacha §2.2), the building blocks of ChaChaPoly and
// XChaChaPoly.
//
//     ChaCha20.xor(key, nonce, 1, in, out, n);   // 32-byte key, 12-byte nonce
//
// Every function that reads the key is :constantTime: the cipher is
// additions, rotations and xors on 32-bit words, with no branch and no table
// indexed by a key or state word. Working copies of the state live in
// secret: locals, so they are wiped when each call returns.
#import "Foundation.xc"
#import "Memory.xc"

class ChaCha20
    {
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

    static secret: u32 _rotl(secret: u32 x, u32 n) : constantTime
        {
        return (x << n) | (x >> (32 - n));
        }

    static void _quarter(secret: u32* x, u32 a, u32 b, u32 c, u32 d) : constantTime
        {
        x[a] = x[a] + x[b]; x[d] = ChaCha20._rotl(x[d] ^ x[a], 16);
        x[c] = x[c] + x[d]; x[b] = ChaCha20._rotl(x[b] ^ x[c], 12);
        x[a] = x[a] + x[b]; x[d] = ChaCha20._rotl(x[d] ^ x[a], 8);
        x[c] = x[c] + x[d]; x[b] = ChaCha20._rotl(x[b] ^ x[c], 7);
        }

    // The 20 rounds (10 column + diagonal pairs) on x, in place.
    static void _rounds(secret: u32* x) : constantTime
        {
        for (u32 i = 0; i < 10; i++)
            {
            ChaCha20._quarter(x, 0, 4, 8, 12);
            ChaCha20._quarter(x, 1, 5, 9, 13);
            ChaCha20._quarter(x, 2, 6, 10, 14);
            ChaCha20._quarter(x, 3, 7, 11, 15);
            ChaCha20._quarter(x, 0, 5, 10, 15);
            ChaCha20._quarter(x, 1, 6, 11, 12);
            ChaCha20._quarter(x, 2, 7, 8, 13);
            ChaCha20._quarter(x, 3, 4, 9, 14);
            }
        }

    // The initial state: the constant "expand 32-byte k", the key, then
    // four words the caller fills (counter and nonce, or HChaCha's nonce).
    static void _setup(secret: u32* s, secret: u8* key) : constantTime
        {
        s[0] = 0x61707865;
        s[1] = 0x3320646e;
        s[2] = 0x79622d32;
        s[3] = 0x6b206574;
        for (u32 i = 0; i < 8; i++)
            s[4 + i] = ChaCha20._ld32(key + i * 4);
        }

    // One 64-byte keystream block for a 32-byte key, a block counter and a
    // 12-byte nonce (RFC 8439 §2.3).
    static void block(secret: u8* out, secret: u8* key, u32 counter, u8* nonce) : constantTime
        {
        secret: u32 s[16];
        secret: u32 x[16];
        ChaCha20._setup(&s[0], key);
        s[12] = counter;
        s[13] = ChaCha20._ld32(nonce);
        s[14] = ChaCha20._ld32(nonce + 4);
        s[15] = ChaCha20._ld32(nonce + 8);
        for (u32 i = 0; i < 16; i++)
            x[i] = s[i];
        ChaCha20._rounds(&x[0]);
        for (u32 i = 0; i < 16; i++)
            ChaCha20._st32(out + i * 4, x[i] + s[i]);
        }

    // src xor the keystream into dst, n bytes, starting at block `counter`
    // (RFC 8439 §2.4). src and dst may be the same buffer. The counter is
    // 32 bits, so one key and nonce cover at most 256 GB; a longer stream
    // wraps, which callers keep below by limiting n.
    static void xor(secret: u8* key, u8* nonce, u32 counter, u8* src, u8* dst, u32 n) : constantTime
        {
        secret: u8 ks[64];
        u32 at = 0;
        while (at < n)
            {
            ChaCha20.block(&ks[0], key, counter, nonce);
            u32 k = n - at;
            if (k > 64)
                k = 64;
            for (u32 i = 0; i < k; i++)
                dst[at + i] = declassify(src[at + i] ^ ks[i]);
            at = at + k;
            counter = counter + 1;
            }
        }

    // HChaCha20: a 32-byte subkey from a 32-byte key and a 16-byte nonce
    // (draft-irtf-cfrg-xchacha §2.2): the rounds without the final addition,
    // keeping words 0–3 and 12–15.
    static void hchacha(secret: u8* out, secret: u8* key, u8* nonce) : constantTime
        {
        secret: u32 x[16];
        ChaCha20._setup(&x[0], key);
        for (u32 i = 0; i < 4; i++)
            x[12 + i] = ChaCha20._ld32(nonce + i * 4);
        ChaCha20._rounds(&x[0]);
        for (u32 i = 0; i < 4; i++)
            {
            ChaCha20._st32(out + i * 4, x[i]);
            ChaCha20._st32(out + 16 + i * 4, x[12 + i]);
            }
        }
    }
