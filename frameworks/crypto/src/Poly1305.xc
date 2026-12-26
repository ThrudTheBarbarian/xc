// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// Poly1305.xc — the Poly1305 one-time authenticator (RFC 8439 §2.5): a
// 16-byte tag over a message under a 32-byte one-time key.
//
//     Poly1305* p = new Poly1305();
//     p.start(key);                       // 32 bytes, used for one message only
//     p.update(msg, n);
//     p.finish(&tag[0]);                  // 16 bytes
//
// The accumulator is five 26-bit limbs multiplied in 64 bits, so every target
// with 64-bit integers runs the same code. The state is secret: (wiped when
// the object is freed), and every step is :constantTime: the final reduction
// selects with a mask, not a branch.
#import "Foundation.xc"
#import "Memory.xc"

class Poly1305
    {
    secret: u32 _r[5];
    secret: u32 _h[5];
    secret: u32 _pad[4];
    secret: u8 _buf[16];
    u32 _used;

    static secret: u32 _ld32(secret: u8* p) : constantTime
        {
        return (u32)p[0] | ((u32)p[1] << 8) | ((u32)p[2] << 16) | ((u32)p[3] << 24);
        }

    // Take a 32-byte one-time key: r (clamped) and the pad s.
    void start(secret: u8* key) : constantTime
        {
        _r[0] = Poly1305._ld32(key) & 0x3ffffff;
        _r[1] = (Poly1305._ld32(key + 3) >> 2) & 0x3ffff03;
        _r[2] = (Poly1305._ld32(key + 6) >> 4) & 0x3ffc0ff;
        _r[3] = (Poly1305._ld32(key + 9) >> 6) & 0x3f03fff;
        _r[4] = (Poly1305._ld32(key + 12) >> 8) & 0x00fffff;
        for (u32 i = 0; i < 5; i++)
            _h[i] = 0;
        for (u32 i = 0; i < 4; i++)
            _pad[i] = Poly1305._ld32(key + 16 + i * 4);
        _used = 0;
        }

    // One 16-byte block into the accumulator; hibit is 1 << 24 for a full
    // block and 0 for the padded last one.
    void _block(secret: u8* m, u32 hibit) : constantTime
        {
        secret: u64 r0 = (u64)_r[0];
        secret: u64 r1 = (u64)_r[1];
        secret: u64 r2 = (u64)_r[2];
        secret: u64 r3 = (u64)_r[3];
        secret: u64 r4 = (u64)_r[4];
        secret: u64 s1 = r1 * 5;
        secret: u64 s2 = r2 * 5;
        secret: u64 s3 = r3 * 5;
        secret: u64 s4 = r4 * 5;
        secret: u64 h0 = (u64)(_h[0] + (Poly1305._ld32(m) & 0x3ffffff));
        secret: u64 h1 = (u64)(_h[1] + ((Poly1305._ld32(m + 3) >> 2) & 0x3ffffff));
        secret: u64 h2 = (u64)(_h[2] + ((Poly1305._ld32(m + 6) >> 4) & 0x3ffffff));
        secret: u64 h3 = (u64)(_h[3] + ((Poly1305._ld32(m + 9) >> 6) & 0x3ffffff));
        secret: u64 h4 = (u64)(_h[4] + ((Poly1305._ld32(m + 12) >> 8) | hibit));
        secret: u64 d0 = h0 * r0 + h1 * s4 + h2 * s3 + h3 * s2 + h4 * s1;
        secret: u64 d1 = h0 * r1 + h1 * r0 + h2 * s4 + h3 * s3 + h4 * s2;
        secret: u64 d2 = h0 * r2 + h1 * r1 + h2 * r0 + h3 * s4 + h4 * s3;
        secret: u64 d3 = h0 * r3 + h1 * r2 + h2 * r1 + h3 * r0 + h4 * s4;
        secret: u64 d4 = h0 * r4 + h1 * r3 + h2 * r2 + h3 * r1 + h4 * r0;
        secret: u64 c = d0 >> 26;
        _h[0] = (u32)d0 & 0x3ffffff;
        d1 = d1 + c; c = d1 >> 26; _h[1] = (u32)d1 & 0x3ffffff;
        d2 = d2 + c; c = d2 >> 26; _h[2] = (u32)d2 & 0x3ffffff;
        d3 = d3 + c; c = d3 >> 26; _h[3] = (u32)d3 & 0x3ffffff;
        d4 = d4 + c; c = d4 >> 26; _h[4] = (u32)d4 & 0x3ffffff;
        _h[0] = _h[0] + (u32)c * 5;
        _h[1] = _h[1] + (_h[0] >> 26);
        _h[0] = _h[0] & 0x3ffffff;
        }

    // n more bytes of the message.
    void update(u8* p, u32 n) : constantTime
        {
        u32 at = 0;
        if (_used > 0)
            {
            while (_used < 16 && at < n)
                {
                _buf[_used] = p[at];
                _used = _used + 1;
                at = at + 1;
                }
            if (_used < 16)
                return;
            self._block(&_buf[0], 1 << 24);
            _used = 0;
            }
        while (n - at >= 16)
            {
            self._block(p + at, 1 << 24);
            at = at + 16;
            }
        while (at < n)
            {
            _buf[_used] = p[at];
            _used = _used + 1;
            at = at + 1;
            }
        }

    // The 16-byte tag. The object is spent: start() it again for another key.
    void finish(u8* tag) : constantTime
        {
        if (_used > 0)
            {
            _buf[_used] = 1;
            for (u32 i = _used + 1; i < 16; i++)
                _buf[i] = 0;
            self._block(&_buf[0], 0);
            }
        // Carry fully, then compute h + -p and keep it when it does not borrow.
        secret: u32 h0 = _h[0];
        secret: u32 h1 = _h[1];
        secret: u32 h2 = _h[2];
        secret: u32 h3 = _h[3];
        secret: u32 h4 = _h[4];
        secret: u32 c = h1 >> 26; h1 = h1 & 0x3ffffff;
        h2 = h2 + c; c = h2 >> 26; h2 = h2 & 0x3ffffff;
        h3 = h3 + c; c = h3 >> 26; h3 = h3 & 0x3ffffff;
        h4 = h4 + c; c = h4 >> 26; h4 = h4 & 0x3ffffff;
        h0 = h0 + c * 5; c = h0 >> 26; h0 = h0 & 0x3ffffff;
        h1 = h1 + c;
        secret: u32 g0 = h0 + 5; c = g0 >> 26; g0 = g0 & 0x3ffffff;
        secret: u32 g1 = h1 + c; c = g1 >> 26; g1 = g1 & 0x3ffffff;
        secret: u32 g2 = h2 + c; c = g2 >> 26; g2 = g2 & 0x3ffffff;
        secret: u32 g3 = h3 + c; c = g3 >> 26; g3 = g3 & 0x3ffffff;
        secret: u32 g4 = h4 + c - (1 << 26);
        // All ones when g4 did not borrow (h >= p), else zero.
        secret: u32 keep = (g4 >> 31) - 1;
        g0 = g0 & keep; g1 = g1 & keep; g2 = g2 & keep; g3 = g3 & keep; g4 = g4 & keep;
        keep = ~keep;
        h0 = (h0 & keep) | g0;
        h1 = (h1 & keep) | g1;
        h2 = (h2 & keep) | g2;
        h3 = (h3 & keep) | g3;
        h4 = (h4 & keep) | g4;
        // h mod 2^128, then + s.
        secret: u32 w0 = h0 | (h1 << 26);
        secret: u32 w1 = (h1 >> 6) | (h2 << 20);
        secret: u32 w2 = (h2 >> 12) | (h3 << 14);
        secret: u32 w3 = (h3 >> 18) | (h4 << 8);
        secret: u64 f = (u64)w0 + (u64)_pad[0];
        w0 = (u32)f;
        f = (u64)w1 + (u64)_pad[1] + (f >> 32); w1 = (u32)f;
        f = (u64)w2 + (u64)_pad[2] + (f >> 32); w2 = (u32)f;
        f = (u64)w3 + (u64)_pad[3] + (f >> 32); w3 = (u32)f;
        Poly1305._st32(tag, declassify(w0));
        Poly1305._st32(tag + 4, declassify(w1));
        Poly1305._st32(tag + 8, declassify(w2));
        Poly1305._st32(tag + 12, declassify(w3));
        for (u32 i = 0; i < 5; i++)
            {
            _h[i] = 0;
            _r[i] = 0;
            }
        for (u32 i = 0; i < 4; i++)
            _pad[i] = 0;
        Memory.wipe((pointer)&_buf[0], 16);
        _used = 0;
        }

    static void _st32(u8* p, u32 v) : constantTime
        {
        p[0] = (u8)v;
        p[1] = (u8)(v >> 8);
        p[2] = (u8)(v >> 16);
        p[3] = (u8)(v >> 24);
        }

    // The tag of n bytes under a one-time key, in one call.
    static void mac(u8* tag, secret: u8* key, u8* p, u32 n)
        {
        Poly1305* m = new Poly1305();
        m.start(key);
        m.update(p, n);
        m.finish(tag);
        }
    }
