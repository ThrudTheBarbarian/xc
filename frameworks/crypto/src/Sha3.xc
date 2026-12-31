// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// Sha3.xc — the FIPS 202 hashes: SHA3-256, SHA3-512, SHAKE128 and SHAKE256,
// the plain one-shot forms.
//
//     Data* d = Sha3.of(bytes, n);            // SHA3-256, 32 bytes
//     Data* h = Sha3.of512(bytes, n);         // SHA3-512, 64 bytes
//     Data* x = Data.withLength(48);
//     Sha3.shake128(x.bytes(), (u32)48, bytes, n);
//
// What ML-KEM (MlKem.xc) hashes with. All four run :constantTime on a
// secret: message and wipe the sponge state before returning; the length is
// public. Pure xc, the same on every hosted target.
#import "Foundation.xc"
#import "Memory.xc"

u64 _sha3RC[24] = {
    (u64)0x0000000000000001, (u64)0x0000000000008082, (u64)0x800000000000808a, (u64)0x8000000080008000,
    (u64)0x000000000000808b, (u64)0x0000000080000001, (u64)0x8000000080008081, (u64)0x8000000000008009,
    (u64)0x000000000000008a, (u64)0x0000000000000088, (u64)0x0000000080008009, (u64)0x000000008000000a,
    (u64)0x000000008000808b, (u64)0x800000000000008b, (u64)0x8000000000008089, (u64)0x8000000000008003,
    (u64)0x8000000000008002, (u64)0x8000000000000080, (u64)0x000000000000800a, (u64)0x800000008000000a,
    (u64)0x8000000080008081, (u64)0x8000000000008080, (u64)0x0000000080000001, (u64)0x8000000080008008 };
u32 _sha3Rot[24] = { 1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14, 27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44 };
u32 _sha3Pi[24] = { 10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4, 15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1 };

class Sha3
    {
    static secret: u64 _rotl(secret: u64 x, u32 n) : constantTime
        {
        return (x << (u64)n) | (x >> ((u64)64 - (u64)n));
        }

    // The Keccak-f[1600] permutation on 25 lanes.
    static void _permute(secret: u64* st) : constantTime
        {
        secret: u64 bc[5];
        for (u32 r = (u32)0; r < (u32)24; r = r + (u32)1)
            {
            for (u32 i = (u32)0; i < (u32)5; i = i + (u32)1)
                bc[i] = st[i] ^ st[i + 5] ^ st[i + 10] ^ st[i + 15] ^ st[i + 20];
            for (u32 i = (u32)0; i < (u32)5; i = i + (u32)1)
                {
                secret: u64 t = bc[(i + (u32)4) % (u32)5] ^ Sha3._rotl(bc[(i + (u32)1) % (u32)5], (u32)1);
                for (u32 j = (u32)0; j < (u32)25; j = j + (u32)5)
                    st[j + i] = st[j + i] ^ t;
                }
            secret: u64 t = st[1];
            for (u32 i = (u32)0; i < (u32)24; i = i + (u32)1)
                {
                u32 j = _sha3Pi[i];
                secret: u64 s = st[j];
                st[j] = Sha3._rotl(t, _sha3Rot[i]);
                t = s;
                }
            for (u32 j = (u32)0; j < (u32)25; j = j + (u32)5)
                {
                for (u32 i = (u32)0; i < (u32)5; i = i + (u32)1)
                    bc[i] = st[j + i];
                for (u32 i = (u32)0; i < (u32)5; i = i + (u32)1)
                    st[j + i] = st[j + i] ^ ((~bc[(i + (u32)1) % (u32)5]) & bc[(i + (u32)2) % (u32)5]);
                }
            st[0] = st[0] ^ _sha3RC[r];
            }
        }

    static void _absorbByte(secret: u64* st, u32 at, secret: u8 b) : constantTime
        {
        st[at >> (u32)3] = st[at >> (u32)3] ^ ((u64)b << (u64)(8 * (at & (u32)7)));
        }

    // The sponge over a whole message: rate in bytes, pad 0x06 for SHA-3 and
    // 0x1F for SHAKE.
    static void _sponge(secret: u8* out, u32 outLen, secret: u8* p, u32 n, u32 rate, u8 pad) : constantTime
        {
        secret: u64 st[25];
        for (u32 i = (u32)0; i < (u32)25; i = i + (u32)1)
            st[i] = (u64)0;
        u32 at = (u32)0;
        while (n - at >= rate)
            {
            for (u32 i = (u32)0; i < rate; i = i + (u32)1)
                Sha3._absorbByte(&st[0], i, p[at + i]);
            Sha3._permute(&st[0]);
            at = at + rate;
            }
        for (u32 i = (u32)0; i < n - at; i = i + (u32)1)
            Sha3._absorbByte(&st[0], i, p[at + i]);
        Sha3._absorbByte(&st[0], n - at, pad);
        Sha3._absorbByte(&st[0], rate - (u32)1, (u8)0x80);
        Sha3._permute(&st[0]);
        u32 o = (u32)0;
        while (o < outLen)
            {
            for (u32 i = (u32)0; i < rate && o < outLen; i = i + (u32)1)
                {
                out[o] = (u8)(st[i >> (u32)3] >> (u64)(8 * (i & (u32)7)));
                o = o + (u32)1;
                }
            if (o < outLen)
                Sha3._permute(&st[0]);
            }
        Memory.wipe((pointer)&st[0], (u64)200);
        }

    // SHA3-256 into 32 bytes.
    static void sha3_256(secret: u8* out, secret: u8* p, u32 n) : constantTime
        {
        Sha3._sponge(out, (u32)32, p, n, (u32)136, (u8)0x06);
        }

    // SHA3-512 into 64 bytes.
    static void sha3_512(secret: u8* out, secret: u8* p, u32 n) : constantTime
        {
        Sha3._sponge(out, (u32)64, p, n, (u32)72, (u8)0x06);
        }

    // SHAKE128: outLen bytes.
    static void shake128(secret: u8* out, u32 outLen, secret: u8* p, u32 n) : constantTime
        {
        Sha3._sponge(out, outLen, p, n, (u32)168, (u8)0x1f);
        }

    // SHAKE256: outLen bytes.
    static void shake256(secret: u8* out, u32 outLen, secret: u8* p, u32 n) : constantTime
        {
        Sha3._sponge(out, outLen, p, n, (u32)136, (u8)0x1f);
        }

    // The SHA3-256 digest of n bytes, as 32 bytes.
    static Data* of(u8* p, u32 n)
        {
        Data* d = Data.withLength((u32)32);
        Sha3.sha3_256(d.bytes(), p, n);
        return d;
        }

    // The SHA3-512 digest of n bytes, as 64 bytes.
    static Data* of512(u8* p, u32 n)
        {
        Data* d = Data.withLength((u32)64);
        Sha3.sha3_512(d.bytes(), p, n);
        return d;
        }

    // The SHA3-256 digest as 64 lower-case hex characters.
    static String* hex(u8* p, u32 n)
        {
        Data* d = Sha3.of(p, n);
        String* s = new String();
        u8* b = d.bytes();
        for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
            {
            u32 hi = (u32)(b[i] >> (u8)4);
            u32 lo = (u32)(b[i] & (u8)15);
            s.appendByte(hi < (u32)10 ? (u8)((u32)'0' + hi) : (u8)((u32)'a' + hi - (u32)10));
            s.appendByte(lo < (u32)10 ? (u8)((u32)'0' + lo) : (u8)((u32)'a' + lo - (u32)10));
            }
        return s;
        }
    }
