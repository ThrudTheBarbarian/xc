// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// Blake2b.xc — BLAKE2b (RFC 7693): a hash of 1 to 64 bytes, keyed (a MAC)
// with a key of up to 64 bytes or unkeyed.
//
//     Blake2b* b = new Blake2b();
//     b.start(32, key, keyLen);           // keyLen 0: unkeyed (key may be null)
//     b.update(msg, n);
//     b.finish(&digest[0]);               // 32 bytes here
//
//     Blake2b.hash(&digest[0], 64, msg, n);    // in one call, unkeyed
//
// The state is secret: (wiped when the object is freed), so a keyed hash or
// a hash of a password leaves nothing behind, and every step is :constantTime.
// The message length is public.
#import "Foundation.xc"
#import "Memory.xc"

u64 _blake2bIV[8] = {
    (u64)0x6a09e667f3bcc908, (u64)0xbb67ae8584caa73b, (u64)0x3c6ef372fe94f82b, (u64)0xa54ff53a5f1d36f1,
    (u64)0x510e527fade682d1, (u64)0x9b05688c2b3e6c1f, (u64)0x1f83d9abfb41bd6b, (u64)0x5be0cd19137e2179
};

u8 _blake2bSigma[192] = {
     0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15,
    14, 10,  4,  8,  9, 15, 13,  6,  1, 12,  0,  2, 11,  7,  5,  3,
    11,  8, 12,  0,  5,  2, 15, 13, 10, 14,  3,  6,  7,  1,  9,  4,
     7,  9,  3,  1, 13, 12, 11, 14,  2,  6,  5, 10,  4,  0, 15,  8,
     9,  0,  5,  7,  2,  4, 10, 15, 14,  1, 11, 12,  6,  8,  3, 13,
     2, 12,  6, 10,  0, 11,  8,  3,  4, 13,  7,  5, 15, 14,  1,  9,
    12,  5,  1, 15, 14, 13,  4, 10,  0,  7,  6,  3,  9,  2,  8, 11,
    13, 11,  7, 14, 12,  1,  3,  9,  5,  0, 15,  4,  8,  6,  2, 10,
     6, 15, 14,  9, 11,  3,  0,  8, 12,  2, 13,  7,  1,  4, 10,  5,
    10,  2,  8,  4,  7,  6,  1,  5, 15, 11,  9, 14,  3, 12, 13,  0,
     0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15,
    14, 10,  4,  8,  9, 15, 13,  6,  1, 12,  0,  2, 11,  7,  5,  3
};

class Blake2b
    {
    secret: u64 _h[8];
    secret: u64 _v[16];
    secret: u64 _m[16];
    secret: u8 _buf[128];
    u64 _t0;
    u64 _t1;
    u32 _used;
    u32 _outLen;

    static secret: u64 _ld64(secret: u8* p) : constantTime
        {
        return (u64)p[0] | ((u64)p[1] << 8) | ((u64)p[2] << 16) | ((u64)p[3] << 24)
             | ((u64)p[4] << 32) | ((u64)p[5] << 40) | ((u64)p[6] << 48) | ((u64)p[7] << 56);
        }

    static secret: u64 _rotr(secret: u64 x, u32 n) : constantTime
        {
        return (x >> n) | (x << (64 - n));
        }

    void _g(u32 a, u32 b, u32 c, u32 d, u32 x, u32 y) : constantTime
        {
        _v[a] = _v[a] + _v[b] + _m[x];
        _v[d] = Blake2b._rotr(_v[d] ^ _v[a], 32);
        _v[c] = _v[c] + _v[d];
        _v[b] = Blake2b._rotr(_v[b] ^ _v[c], 24);
        _v[a] = _v[a] + _v[b] + _m[y];
        _v[d] = Blake2b._rotr(_v[d] ^ _v[a], 16);
        _v[c] = _v[c] + _v[d];
        _v[b] = Blake2b._rotr(_v[b] ^ _v[c], 63);
        }

    // The compression function F on one 128-byte block; last marks the final one.
    void _compress(secret: u8* p, bool last) : constantTime
        {
        for (u32 i = 0; i < 16; i++)
            _m[i] = Blake2b._ld64(p + i * 8);
        for (u32 i = 0; i < 8; i++)
            {
            _v[i] = _h[i];
            _v[i + 8] = _blake2bIV[i];
            }
        _v[12] = _v[12] ^ _t0;
        _v[13] = _v[13] ^ _t1;
        if (last)
            _v[14] = ~_v[14];
        for (u32 r = 0; r < 12; r++)
            {
            u8* s = &_blake2bSigma[r * 16];
            self._g(0, 4,  8, 12, (u32)s[0],  (u32)s[1]);
            self._g(1, 5,  9, 13, (u32)s[2],  (u32)s[3]);
            self._g(2, 6, 10, 14, (u32)s[4],  (u32)s[5]);
            self._g(3, 7, 11, 15, (u32)s[6],  (u32)s[7]);
            self._g(0, 5, 10, 15, (u32)s[8],  (u32)s[9]);
            self._g(1, 6, 11, 12, (u32)s[10], (u32)s[11]);
            self._g(2, 7,  8, 13, (u32)s[12], (u32)s[13]);
            self._g(3, 4,  9, 14, (u32)s[14], (u32)s[15]);
            }
        for (u32 i = 0; i < 8; i++)
            _h[i] = _h[i] ^ _v[i] ^ _v[i + 8];
        }

    void _count(u32 n)
        {
        _t0 = _t0 + (u64)n;
        if (_t0 < (u64)n)
            _t1 = _t1 + 1;
        }

    // Start a hash of outLen bytes (1 to 64) under a key of keyLen bytes (0
    // to 64; 0 for an unkeyed hash, when key may be null). Returns false, and
    // leaves the object unusable, when a length is out of range.
    bool start(u32 outLen, secret: u8* key, u32 keyLen) : constantTime
        {
        _outLen = 0;
        if (outLen < 1 || outLen > 64 || keyLen > 64)
            return false;
        for (u32 i = 0; i < 8; i++)
            _h[i] = _blake2bIV[i];
        _h[0] = _h[0] ^ ((u64)0x01010000 | ((u64)keyLen << 8) | (u64)outLen);
        _t0 = 0;
        _t1 = 0;
        _used = 0;
        _outLen = outLen;
        Memory.wipe((pointer)&_buf[0], 128);
        if (keyLen > 0)
            {
            for (u32 i = 0; i < keyLen; i++)
                _buf[i] = key[i];
            _used = 128;
            }
        return true;
        }

    // n more bytes of the message.
    void update(secret: u8* p, u32 n) : constantTime
        {
        u32 at = 0;
        while (at < n)
            {
            // A full buffer is compressed only once more input follows, as
            // the last block must be compressed with the final flag.
            if (_used == 128)
                {
                self._count(128);
                self._compress(&_buf[0], false);
                _used = 0;
                }
            u32 k = 128 - _used;
            if (k > n - at)
                k = n - at;
            for (u32 i = 0; i < k; i++)
                _buf[_used + i] = p[at + i];
            _used = _used + k;
            at = at + k;
            }
        }

    // The digest, outLen bytes. The object is spent: start() it again for another.
    void finish(secret: u8* out) : constantTime
        {
        self._count(_used);
        for (u32 i = _used; i < 128; i++)
            _buf[i] = 0;
        self._compress(&_buf[0], true);
        for (u32 i = 0; i < _outLen; i++)
            out[i] = (u8)(_h[i / 8] >> (8 * (i % 8)));
        for (u32 i = 0; i < 8; i++)
            _h[i] = 0;
        for (u32 i = 0; i < 16; i++)
            {
            _v[i] = 0;
            _m[i] = 0;
            }
        Memory.wipe((pointer)&_buf[0], 128);
        _used = 0;
        }

    // The digest length start() was given (0 after a refused start).
    u32 length(void) { return _outLen; }

    // The unkeyed hash of n bytes, outLen of them (1 to 64), in one call.
    static void hash(secret: u8* out, u32 outLen, secret: u8* p, u32 n)
        {
        Blake2b* b = new Blake2b();
        if (b.start(outLen, (u8*)0, 0))
            {
            b.update(p, n);
            b.finish(out);
            }
        }

    // The keyed hash (a MAC) of n bytes in one call.
    static void mac(secret: u8* out, u32 outLen, secret: u8* key, u32 keyLen, secret: u8* p, u32 n)
        {
        Blake2b* b = new Blake2b();
        if (b.start(outLen, key, keyLen))
            {
            b.update(p, n);
            b.finish(out);
            }
        }
    }
