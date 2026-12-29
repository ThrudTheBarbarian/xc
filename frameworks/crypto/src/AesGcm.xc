// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.
//
// The GHASH multiply below follows BearSSL's ghash_ctmul64
// (src/hash/ghash_ctmul64.c, commit a8f933a27b14eaf3a348fe9b294bf4262dbb216c):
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

// AesGcm.xc — authenticated encryption with AES-GCM (NIST SP 800-38D), with
// 128-, 192- or 256-bit keys and a 16-byte tag.
//
//     SymmetricKey* key = SymmetricKey.generate(32);
//     Data* box = AesGcm.seal(key, plaintext, aad);    // nonce || ciphertext || tag
//     secret: Data* pt = AesGcm.open(key, box, aad);   // null if anything was changed
//
// seal picks a 12-byte nonce at random, so one key should seal no more than
// about 2^32 messages. sealWithNonce/openWithNonce take the nonce from the
// caller, for protocols that fix it themselves (TLS, say); it may be any
// length but empty, 12 bytes being the usual one, and must never repeat
// under one key. aad, data authenticated but not encrypted, may be null.
//
// Everything runs in constant time without tables: AES is bitsliced
// (Aes.xc) and GHASH multiplies in GF(2^128) with integer multiplies whose
// carries are masked away, so nothing is indexed or branched on by key,
// nonce or data. open checks the tag (in constant time) before it decrypts.
//
// Where the CPU has AES and carry-less multiply instructions (Aes.hardware),
// the counter-mode blocks and GHASH go through xcc's kernels for them
// instead, __xc_aes_ctr and __xc_ghash, which are constant time too; the
// single blocks (H, the tag's mask, a partial last block) stay bitsliced.
// The two paths give the same bytes. XC_CRYPTO_SOFT=1 keeps the bitsliced
// code everywhere.
#import "Foundation.xc"
#import "Memory.xc"
#import "SecureRandom.xc"
#import "Aes.xc"
#import "Keys.xc"

// GHASH (SP 800-38D §6.4) under a hash key H.
class Ghash
    {
    secret: u64 _h[6];      // h0, h1, h2 = h0 ^ h1, and the three bit-reversed
    secret: u64 _y0;
    secret: u64 _y1;
    secret: u8 _hb[16];     // H as bytes, for the hardware path

    // The carry-less product's low 64 bits: each integer multiply sees one
    // bit in four, so no carry reaches a bit that is kept.
    static secret: u64 _bmul(secret: u64 x, secret: u64 y) : constantTime
        {
        secret: u64 x0 = x & (u64)0x1111111111111111;
        secret: u64 x1 = x & (u64)0x2222222222222222;
        secret: u64 x2 = x & (u64)0x4444444444444444;
        secret: u64 x3 = x & (u64)0x8888888888888888;
        secret: u64 y0 = y & (u64)0x1111111111111111;
        secret: u64 y1 = y & (u64)0x2222222222222222;
        secret: u64 y2 = y & (u64)0x4444444444444444;
        secret: u64 y3 = y & (u64)0x8888888888888888;
        secret: u64 z0 = (x0 * y0) ^ (x1 * y3) ^ (x2 * y2) ^ (x3 * y1);
        secret: u64 z1 = (x0 * y1) ^ (x1 * y0) ^ (x2 * y3) ^ (x3 * y2);
        secret: u64 z2 = (x0 * y2) ^ (x1 * y1) ^ (x2 * y0) ^ (x3 * y3);
        secret: u64 z3 = (x0 * y3) ^ (x1 * y2) ^ (x2 * y1) ^ (x3 * y0);
        return (z0 & (u64)0x1111111111111111) | (z1 & (u64)0x2222222222222222)
             | (z2 & (u64)0x4444444444444444) | (z3 & (u64)0x8888888888888888);
        }

    static secret: u64 _rev(secret: u64 v) : constantTime
        {
        secret: u64 x = v;
        x = ((x & (u64)0x5555555555555555) << 1) | ((x >> 1) & (u64)0x5555555555555555);
        x = ((x & (u64)0x3333333333333333) << 2) | ((x >> 2) & (u64)0x3333333333333333);
        x = ((x & (u64)0x0F0F0F0F0F0F0F0F) << 4) | ((x >> 4) & (u64)0x0F0F0F0F0F0F0F0F);
        x = ((x & (u64)0x00FF00FF00FF00FF) << 8) | ((x >> 8) & (u64)0x00FF00FF00FF00FF);
        x = ((x & (u64)0x0000FFFF0000FFFF) << 16) | ((x >> 16) & (u64)0x0000FFFF0000FFFF);
        return (x << 32) | (x >> 32);
        }

    static secret: u64 _ld64(secret: u8* p) : constantTime
        {
        secret: u64 v = 0;
        for (u32 i = 0; i < 8; i++)
            v = (v << 8) | (u64)p[i];
        return v;
        }

    static void _st64(secret: u8* p, secret: u64 v) : constantTime
        {
        for (u32 i = 0; i < 8; i++)
            p[i] = (u8)(v >> (u64)(56 - 8 * i));
        }

    // Start with the 16-byte hash key and Y = 0.
    void start(secret: u8* h) : constantTime
        {
        _h[1] = Ghash._ld64(h);
        _h[0] = Ghash._ld64(h + 8);
        _h[2] = _h[0] ^ _h[1];
        _h[3] = Ghash._rev(_h[0]);
        _h[4] = Ghash._rev(_h[1]);
        _h[5] = _h[3] ^ _h[4];
        _y0 = 0;
        _y1 = 0;
        for (u32 i = 0; i < 16; i++)
            _hb[i] = h[i];
        }

    // Y = (Y ^ block) * H.
    void _block(secret: u8* src) : constantTime
        {
        secret: u64 y1 = _y1 ^ Ghash._ld64(src);
        secret: u64 y0 = _y0 ^ Ghash._ld64(src + 8);
        secret: u64 y0r = Ghash._rev(y0);
        secret: u64 y1r = Ghash._rev(y1);
        secret: u64 y2 = y0 ^ y1;
        secret: u64 y2r = y0r ^ y1r;
        secret: u64 z0 = Ghash._bmul(y0, _h[0]);
        secret: u64 z1 = Ghash._bmul(y1, _h[1]);
        secret: u64 z2 = Ghash._bmul(y2, _h[2]);
        secret: u64 z0h = Ghash._bmul(y0r, _h[3]);
        secret: u64 z1h = Ghash._bmul(y1r, _h[4]);
        secret: u64 z2h = Ghash._bmul(y2r, _h[5]);
        z2 = z2 ^ z0 ^ z1;
        z2h = z2h ^ z0h ^ z1h;
        z0h = Ghash._rev(z0h) >> 1;
        z1h = Ghash._rev(z1h) >> 1;
        z2h = Ghash._rev(z2h) >> 1;
        secret: u64 v0 = z0;
        secret: u64 v1 = z0h ^ z2;
        secret: u64 v2 = z1 ^ z2h;
        secret: u64 v3 = z1h;
        v3 = (v3 << 1) | (v2 >> 63);
        v2 = (v2 << 1) | (v1 >> 63);
        v1 = (v1 << 1) | (v0 >> 63);
        v0 = v0 << 1;
        v2 = v2 ^ v0 ^ (v0 >> 1) ^ (v0 >> 2) ^ (v0 >> 7);
        v1 = v1 ^ (v0 << 63) ^ (v0 << 62) ^ (v0 << 57);
        v3 = v3 ^ v1 ^ (v1 >> 1) ^ (v1 >> 2) ^ (v1 >> 7);
        v2 = v2 ^ (v1 << 63) ^ (v1 << 62) ^ (v1 << 57);
        _y0 = v2;
        _y1 = v3;
        }

    // count whole 16-byte blocks: by the CPU's carry-less multiply where
    // Aes.hardware() says it has one, else bitsliced.
    void _blocks(secret: u8* src, u32 count)
        {
        if (Aes.hardware())
            {
            secret: u8 y[16];
            Ghash._st64(&y[0], _y1);
            Ghash._st64(&y[8], _y0);
            __xc_ghash(&_hb[0], &y[0], src, count);
            _y1 = Ghash._ld64(&y[0]);
            _y0 = Ghash._ld64(&y[8]);
            Memory.wipe((pointer)&y[0], 16);
            return;
            }
        for (u32 i = 0; i < count; i++)
            self._block(src + (i << 4));
        }

    // Hash n bytes, the last block padded with zeros.
    void update(u8* data, u32 n)
        {
        u32 at = n & 0xFFFFFFF0;
        if (at != 0)
            self._blocks(data, n >> 4);
        if (at < n)
            {
            secret: u8 pad[16];
            for (u32 i = 0; i < 16; i++)
                pad[i] = 0;
            for (u32 i = 0; at + i < n; i++)
                pad[i] = data[at + i];
            self._blocks(&pad[0], 1);
            Memory.wipe((pointer)&pad[0], 16);
            }
        }

    // Hash the lengths block: the two lengths in bits, big-endian.
    void lengths(u64 aBits, u64 cBits)
        {
        u8 b[16];
        Ghash._st64(&b[0], aBits);
        Ghash._st64(&b[8], cBits);
        self._blocks(&b[0], 1);
        }

    // The 16-byte result.
    void finish(secret: u8* out) : constantTime
        {
        Ghash._st64(out, _y1);
        Ghash._st64(out + 8, _y0);
        }
    }

class AesGcm
    {
    static u32 nonceLength(void) { return 12; }
    static u32 tagLength(void) { return 16; }

    static bool _keyLength(u32 n) { return n == 16 || n == 24 || n == 32; }

    // Increment the counter block's last 32 bits, big-endian.
    static void _inc32(secret: u8* cb) : constantTime
        {
        secret: u32 c = ((u32)cb[12] << 24) | ((u32)cb[13] << 16) | ((u32)cb[14] << 8) | (u32)cb[15];
        c = c + 1;
        cb[12] = (u8)(c >> 24);
        cb[13] = (u8)(c >> 16);
        cb[14] = (u8)(c >> 8);
        cb[15] = (u8)c;
        }

    // The FIPS 197 schedule into rk and its rounds when the hardware path
    // is taken, else 0 (rk untouched).
    static u32 _hwSchedule(secret: u8* rk, secret: u8* key, u32 keyLen)
        {
        if (!Aes.hardware())
            return 0;
        return Aes.fipsSchedule(rk, key, keyLen);
        }

    // H and the pre-counter block J0 for the nonce (§7.1 steps 1 and 2).
    static void _setup(Aes* a, Ghash* g, secret: u8* j0, u8* nonce, u32 nonceLen)
        {
        secret: u8 h[16];
        for (u32 i = 0; i < 16; i++)
            h[i] = 0;
        a.encrypt(&h[0], &h[0]);
        g.start(&h[0]);
        if (nonceLen == 12)
            {
            for (u32 i = 0; i < 12; i++)
                j0[i] = nonce[i];
            j0[12] = 0;
            j0[13] = 0;
            j0[14] = 0;
            j0[15] = 1;
            }
        else
            {
            Ghash* gj = new Ghash();
            gj.start(&h[0]);
            gj.update(nonce, nonceLen);
            gj.lengths(0, (u64)nonceLen * 8);
            gj.finish(j0);
            }
        Memory.wipe((pointer)&h[0], 16);
        }

    // CTR mode from the block after J0: out = in ^ keystream, n bytes. rk
    // and rounds are the FIPS 197 schedule (Aes.fipsSchedule) for the
    // hardware path, or rounds 0 for the bitsliced one.
    static void _ctr(Aes* a, secret: u8* rk, u32 rounds, secret: u8* j0, u8* src, secret: u8* out, u32 n)
        {
        secret: u8 cb[16];
        secret: u8 cb2[16];
        secret: u8 ks[32];
        for (u32 i = 0; i < 16; i++)
            cb[i] = j0[i];
        if (rounds != 0)
            {
            // The whole blocks by the CPU's AES, which leaves cb at the
            // counter after them; a partial last block bitsliced.
            AesGcm._inc32(&cb[0]);
            u32 whole = n >> 4;
            if (whole != 0)
                __xc_aes_ctr(rk, rounds, &cb[0], src, out, whole);
            u32 rest = whole << 4;
            if (rest < n)
                {
                a.encrypt(&ks[0], &cb[0]);
                for (u32 i = 0; rest + i < n; i++)
                    out[rest + i] = src[rest + i] ^ ks[i];
                }
            Memory.wipe((pointer)&ks[0], 32);
            Memory.wipe((pointer)&cb[0], 16);
            return;
            }
        u32 at = 0;
        while (at < n)
            {
            AesGcm._inc32(&cb[0]);
            for (u32 i = 0; i < 16; i++)
                cb2[i] = cb[i];
            AesGcm._inc32(&cb2[0]);
            a.encrypt2(&ks[0], &cb[0], &ks[16], &cb2[0]);
            u32 take = n - at < 32 ? n - at : 32;
            for (u32 i = 0; i < take; i++)
                out[at + i] = src[at + i] ^ ks[i];
            at = at + take;
            if (take > 16)
                AesGcm._inc32(&cb[0]);
            }
        Memory.wipe((pointer)&ks[0], 32);
        Memory.wipe((pointer)&cb[0], 16);
        Memory.wipe((pointer)&cb2[0], 16);
        }

    // The tag: GHASH over aad and ciphertext, then encrypted J0 (§7.1 steps 5 and 6).
    static void _tag(Aes* a, Ghash* g, secret: u8* j0, u8* aad, u32 aadLen, u8* ct, u32 ctLen, u8* tag)
        {
        g.update(aad, aadLen);
        g.update(ct, ctLen);
        g.lengths((u64)aadLen * 8, (u64)ctLen * 8);
        secret: u8 s[16];
        secret: u8 ej[16];
        g.finish(&s[0]);
        a.encrypt(&ej[0], j0);
        for (u32 i = 0; i < 16; i++)
            tag[i] = declassify(s[i] ^ ej[i]);
        Memory.wipe((pointer)&s[0], 16);
        Memory.wipe((pointer)&ej[0], 16);
        }

    static void _seal(secret: u8* key, u32 keyLen, u8* nonce, u32 nonceLen, u8* p, u32 n,
                      u8* aad, u32 aadLen, u8* out, u8* tag)
        {
        Aes* a = new Aes();
        a.start(key, keyLen);
        Ghash* g = new Ghash();
        secret: u8 j0[16];
        secret: u8 rk[240];
        u32 rounds = AesGcm._hwSchedule(&rk[0], key, keyLen);
        AesGcm._setup(a, g, &j0[0], nonce, nonceLen);
        AesGcm._ctr(a, &rk[0], rounds, &j0[0], p, out, n);
        AesGcm._tag(a, g, &j0[0], aad, aadLen, out, n, tag);
        Memory.wipe((pointer)&j0[0], 16);
        Memory.wipe((pointer)&rk[0], 240);
        }

    static bool _open(secret: u8* key, u32 keyLen, u8* nonce, u32 nonceLen, u8* ct, u32 n, u8* tag,
                      u8* aad, u32 aadLen, u8* out)
        {
        Aes* a = new Aes();
        a.start(key, keyLen);
        Ghash* g = new Ghash();
        secret: u8 j0[16];
        secret: u8 rk[240];
        u8 want[16];
        AesGcm._setup(a, g, &j0[0], nonce, nonceLen);
        AesGcm._tag(a, g, &j0[0], aad, aadLen, ct, n, &want[0]);
        bool ok = Memory.equal((pointer)&want[0], (pointer)tag, 16);
        if (ok)
            {
            u32 rounds = AesGcm._hwSchedule(&rk[0], key, keyLen);
            AesGcm._ctr(a, &rk[0], rounds, &j0[0], ct, out, n);
            }
        Memory.wipe((pointer)&j0[0], 16);
        Memory.wipe((pointer)&rk[0], 240);
        return ok;
        }

    static u8* _aadBytes(Data* aad) { return aad != (Data*)0 ? aad.bytes() : (u8*)0; }
    static u32 _aadLength(Data* aad) { return aad != (Data*)0 ? aad.length() : 0; }

    // ciphertext || tag under a caller's nonce, or null for a key that is not
    // 16, 24 or 32 bytes or an empty nonce.
    static Data* sealWithNonce(SymmetricKey* key, Data* nonce, Data* plaintext, Data* aad)
        {
        if (key == (SymmetricKey*)0 || !AesGcm._keyLength(key.length()) || nonce == (Data*)0
            || nonce.length() == 0 || plaintext == (Data*)0)
            return (Data*)0;
        u32 n = plaintext.length();
        Data* out = Data.withLength(n + 16);
        AesGcm._seal(key._raw(), key.length(), nonce.bytes(), nonce.length(), plaintext.bytes(), n,
                     AesGcm._aadBytes(aad), AesGcm._aadLength(aad), out.bytes(), out.bytes() + n);
        return out;
        }

    // The plaintext of ciphertext || tag under a caller's nonce, or null when
    // the tag does not match (or the key, nonce or box has the wrong length).
    static secret: Data* openWithNonce(SymmetricKey* key, Data* nonce, Data* box, Data* aad)
        {
        if (key == (SymmetricKey*)0 || !AesGcm._keyLength(key.length()) || nonce == (Data*)0
            || nonce.length() == 0 || box == (Data*)0 || box.length() < 16)
            return (Data*)0;
        u32 n = box.length() - 16;
        secret: Data* out = Data.withLength(n);
        if (!AesGcm._open(key._raw(), key.length(), nonce.bytes(), nonce.length(), box.bytes(), n,
                          box.bytes() + n, AesGcm._aadBytes(aad), AesGcm._aadLength(aad), out.bytes()))
            return (Data*)0;
        return out;
        }

    // nonce || ciphertext || tag, under a random 12-byte nonce.
    static Data* seal(SymmetricKey* key, Data* plaintext, Data* aad)
        {
        if (key == (SymmetricKey*)0 || !AesGcm._keyLength(key.length()) || plaintext == (Data*)0)
            return (Data*)0;
        u32 n = plaintext.length();
        Data* out = Data.withLength(12 + n + 16);
        u8* o = out.bytes();
        if (!SecureRandom.fill(o, 12))
            return (Data*)0;
        AesGcm._seal(key._raw(), key.length(), o, 12, plaintext.bytes(), n,
                     AesGcm._aadBytes(aad), AesGcm._aadLength(aad), o + 12, o + 12 + n);
        return out;
        }

    // The plaintext of a box from seal, or null.
    static secret: Data* open(SymmetricKey* key, Data* box, Data* aad)
        {
        if (key == (SymmetricKey*)0 || !AesGcm._keyLength(key.length()) || box == (Data*)0 || box.length() < 28)
            return (Data*)0;
        u32 n = box.length() - 28;
        u8* b = box.bytes();
        secret: Data* out = Data.withLength(n);
        if (!AesGcm._open(key._raw(), key.length(), b, 12, b + 12, n, b + 12 + n,
                          AesGcm._aadBytes(aad), AesGcm._aadLength(aad), out.bytes()))
            return (Data*)0;
        return out;
        }
    }
