// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// HmacSha256.xc — HMAC-SHA-256 (RFC 2104, FIPS 198-1) under a secret key,
// in constant time.
//
//     secret: Data* tag = HmacSha256.of(key, message);   // 32 bytes
//
//     HmacSha256* h = new HmacSha256();
//     h.start(key, keyLen);               // any length; over 64 bytes is hashed first
//     h.update(msg, n);
//     h.finish(&tag[0]);                  // 32 bytes
//
// The SHA-256 under it (FIPS 180-4) is its own streaming copy, not the
// one-shot Sha256.of, which is for public data: here the state and the key
// blocks are secret: fields, wiped when the object is freed, and every step
// is :constantTime. The rounds index only by round number. Lengths are
// public. The ECDSA nonce (RFC 6979, in P256.xc) is derived with this.
#import "Foundation.xc"
#import "Memory.xc"
#import "Sha256.xc"

class HmacSha256
    {
    secret: u32 _h[8];
    secret: u8 _buf[64];
    secret: u8 _key[64];    // the key, or its digest, padded with zeros
    u32 _used;
    u64 _total;

    static secret: u32 _rotr(secret: u32 x, u32 n) : constantTime
        {
        return (x >> n) | (x << (32 - n));
        }

    // One 64-byte block into the state.
    static void _block(secret: u32* h, secret: u8* p) : constantTime
        {
        secret: u32 w[64];
        for (u32 i = 0; i < 16; i++)
            w[i] = ((u32)p[i * 4] << 24) | ((u32)p[i * 4 + 1] << 16)
                 | ((u32)p[i * 4 + 2] << 8) | (u32)p[i * 4 + 3];
        for (u32 i = 16; i < 64; i++)
            {
            secret: u32 s0 = HmacSha256._rotr(w[i - 15], 7) ^ HmacSha256._rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
            secret: u32 s1 = HmacSha256._rotr(w[i - 2], 17) ^ HmacSha256._rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
            }
        secret: u32 a = h[0];
        secret: u32 b = h[1];
        secret: u32 c = h[2];
        secret: u32 d = h[3];
        secret: u32 e = h[4];
        secret: u32 f = h[5];
        secret: u32 g = h[6];
        secret: u32 hh = h[7];
        for (u32 i = 0; i < 64; i++)
            {
            secret: u32 S1 = HmacSha256._rotr(e, 6) ^ HmacSha256._rotr(e, 11) ^ HmacSha256._rotr(e, 25);
            secret: u32 ch = (e & f) ^ ((~e) & g);
            secret: u32 t1 = hh + S1 + ch + _sha256K[i] + w[i];
            secret: u32 S0 = HmacSha256._rotr(a, 2) ^ HmacSha256._rotr(a, 13) ^ HmacSha256._rotr(a, 22);
            secret: u32 maj = (a & b) ^ (a & c) ^ (b & c);
            secret: u32 t2 = S0 + maj;
            hh = g;
            g = f;
            f = e;
            e = d + t1;
            d = c;
            c = b;
            b = a;
            a = t1 + t2;
            }
        h[0] = h[0] + a;
        h[1] = h[1] + b;
        h[2] = h[2] + c;
        h[3] = h[3] + d;
        h[4] = h[4] + e;
        h[5] = h[5] + f;
        h[6] = h[6] + g;
        h[7] = h[7] + hh;
        Memory.wipe((pointer)&w[0], 256);
        }

    // SHA-256: a new hash, more input, and the digest.
    void _shaStart(void) : constantTime
        {
        _h[0] = 0x6a09e667;
        _h[1] = 0xbb67ae85;
        _h[2] = 0x3c6ef372;
        _h[3] = 0xa54ff53a;
        _h[4] = 0x510e527f;
        _h[5] = 0x9b05688c;
        _h[6] = 0x1f83d9ab;
        _h[7] = 0x5be0cd19;
        _used = 0;
        _total = 0;
        }

    void _shaUpdate(secret: u8* p, u32 n) : constantTime
        {
        _total = _total + (u64)n;
        u32 at = 0;
        while (at < n)
            {
            u32 k = 64 - _used;
            if (k > n - at)
                k = n - at;
            for (u32 i = 0; i < k; i++)
                _buf[_used + i] = p[at + i];
            _used = _used + k;
            at = at + k;
            if (_used == 64)
                {
                HmacSha256._block(&_h[0], &_buf[0]);
                _used = 0;
                }
            }
        }

    // The tail: a 1 bit, zeros, and the bit length in 8 big-endian bytes.
    void _shaFinish(secret: u8* out) : constantTime
        {
        u64 bits = _total * 8;
        _buf[_used] = 0x80;
        for (u32 i = _used + 1; i < 64; i++)
            _buf[i] = 0;
        if (_used >= 56)
            {
            HmacSha256._block(&_h[0], &_buf[0]);
            for (u32 i = 0; i < 56; i++)
                _buf[i] = 0;
            }
        for (u32 i = 0; i < 8; i++)
            _buf[63 - i] = (u8)(bits >> (8 * (u64)i));
        HmacSha256._block(&_h[0], &_buf[0]);
        for (u32 i = 0; i < 8; i++)
            {
            out[i * 4] = (u8)(_h[i] >> 24);
            out[i * 4 + 1] = (u8)(_h[i] >> 16);
            out[i * 4 + 2] = (u8)(_h[i] >> 8);
            out[i * 4 + 3] = (u8)_h[i];
            }
        Memory.wipe((pointer)&_h[0], 32);
        Memory.wipe((pointer)&_buf[0], 64);
        _used = 0;
        }

    // The inner hash begun: SHA-256 over the key block XOR 0x36.
    void _inner(void) : constantTime
        {
        secret: u8 pad[64];
        for (u32 i = 0; i < 64; i++)
            pad[i] = _key[i] ^ 0x36;
        self._shaStart();
        self._shaUpdate(&pad[0], 64);
        Memory.wipe((pointer)&pad[0], 64);
        }

    // Start a MAC under a key of keyLen bytes (any length; 0 when key may be null).
    void start(secret: u8* key, u32 keyLen) : constantTime
        {
        Memory.wipe((pointer)&_key[0], 64);
        if (keyLen > 64)
            {
            self._shaStart();
            self._shaUpdate(key, keyLen);
            self._shaFinish(&_key[0]);
            }
        else
            {
            for (u32 i = 0; i < keyLen; i++)
                _key[i] = key[i];
            }
        self._inner();
        }

    // n more bytes of the message.
    void update(secret: u8* p, u32 n) : constantTime
        {
        self._shaUpdate(p, n);
        }

    // The 32-byte MAC. The object then starts over under the same key, so
    // it can MAC another message without start().
    void finish(secret: u8* out) : constantTime
        {
        secret: u8 t[32];
        self._shaFinish(&t[0]);
        secret: u8 pad[64];
        for (u32 i = 0; i < 64; i++)
            pad[i] = _key[i] ^ 0x5c;
        self._shaStart();
        self._shaUpdate(&pad[0], 64);
        self._shaUpdate(&t[0], 32);
        self._shaFinish(out);
        Memory.wipe((pointer)&t[0], 32);
        Memory.wipe((pointer)&pad[0], 64);
        self._inner();
        }

    // The MAC of a message under a key, as a secret Data of 32 bytes. Either
    // may be empty; a null one counts as empty.
    static secret: Data* of(secret: Data* key, secret: Data* message)
        {
        HmacSha256* h = new HmacSha256();
        u32 kn = declassify(key != (Data*)0) ? declassify(key.length()) : 0;
        u32 mn = declassify(message != (Data*)0) ? declassify(message.length()) : 0;
        h.start(kn > 0 ? key.bytes() : (u8*)0, kn);
        if (mn > 0)
            h.update(message.bytes(), mn);
        secret: Data* d = Data.withLength(32);
        h.finish(d.bytes());
        return d;
        }
    }
