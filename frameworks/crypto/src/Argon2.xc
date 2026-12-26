// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// Argon2.xc — the Argon2 password hash (RFC 9106, version 0x13). Argon2id is
// the one to use; Argon2d and Argon2i are here for completeness and for
// interoperating with data that already uses them.
//
//     u8 key[32];
//     Argon2.id(&key[0], 32, pwd, pwdLen, salt, saltLen, 3, 65536, 4);
//         // 3 passes over 64 MiB in 4 lanes (RFC 9106 §4's second choice)
//
// The password, the optional secret key and the result are secret:. The
// memory is secret storage, wiped before the call returns. Argon2id's first
// half (pass 0, slices 0 and 1) chooses the blocks it reads from public
// values only; its second half, like all of Argon2d, chooses them from the
// memory's contents. That is the design (RFC 9106 §3.4.1.3): it is what makes
// the hash expensive on parallel hardware, and it means those reads are not
// independent of the password. The code says so where it happens, with
// declassify. The lanes are filled one after another on the calling thread.
#import "Foundation.xc"
#import "Memory.xc"
#import "Blake2b.xc"

#define ARGON2_D  0
#define ARGON2_I  1
#define ARGON2_ID 2

class Argon2
    {
    static void _le32(secret: u8* p, u32 v) : constantTime
        {
        p[0] = (u8)v;
        p[1] = (u8)(v >> 8);
        p[2] = (u8)(v >> 16);
        p[3] = (u8)(v >> 24);
        }

    static void _put32(Blake2b* b, u32 v)
        {
        u8 t[4];
        Argon2._le32(&t[0], v);
        b.update(&t[0], 4);
        }

    // H' (RFC 9106 §3.3): outLen bytes from the n bytes at x.
    static void _hprime(secret: u8* out, u32 outLen, secret: u8* x, u32 n) : constantTime
        {
        Blake2b* b = new Blake2b();
        u8 len[4];
        Argon2._le32(&len[0], outLen);
        if (outLen <= 64)
            {
            b.start(outLen, (u8*)0, 0);
            b.update(&len[0], 4);
            b.update(x, n);
            b.finish(out);
            return;
            }
        secret: u8 v[64];
        b.start(64, (u8*)0, 0);
        b.update(&len[0], 4);
        b.update(x, n);
        b.finish(&v[0]);
        u32 at = 0;
        // Each 64-byte V gives its first 32 bytes, until 64 or fewer are
        // left; the last V is that long and given whole.
        while (outLen - at > 64)
            {
            for (u32 i = 0; i < 32; i++)
                out[at + i] = v[i];
            at = at + 32;
            u32 next = outLen - at > 64 ? 64 : outLen - at;
            b.start(next, (u8*)0, 0);
            b.update(&v[0], 64);
            b.finish(&v[0]);
            }
        for (u32 i = 0; i < outLen - at; i++)
            out[at + i] = v[i];
        Memory.wipe((pointer)&v[0], 64);
        }

    static secret: u64 _rotr(secret: u64 x, u32 n) : constantTime
        {
        return (x >> n) | (x << (64 - n));
        }

    // BlaMka's multiply-add: x + y + 2 * lo32(x) * lo32(y).
    static secret: u64 _fb(secret: u64 x, secret: u64 y) : constantTime
        {
        return x + y + 2 * (x & 0xffffffff) * (y & 0xffffffff);
        }

    static void _gb(secret: u64* v, u32 a, u32 b, u32 c, u32 d) : constantTime
        {
        v[a] = Argon2._fb(v[a], v[b]);
        v[d] = Argon2._rotr(v[d] ^ v[a], 32);
        v[c] = Argon2._fb(v[c], v[d]);
        v[b] = Argon2._rotr(v[b] ^ v[c], 24);
        v[a] = Argon2._fb(v[a], v[b]);
        v[d] = Argon2._rotr(v[d] ^ v[a], 16);
        v[c] = Argon2._fb(v[c], v[d]);
        v[b] = Argon2._rotr(v[b] ^ v[c], 63);
        }

    // The permutation P on the 16 words at x[0..15] of v.
    static void _p(secret: u64* v, u32* x) : constantTime
        {
        Argon2._gb(v, x[0], x[4], x[8],  x[12]);
        Argon2._gb(v, x[1], x[5], x[9],  x[13]);
        Argon2._gb(v, x[2], x[6], x[10], x[14]);
        Argon2._gb(v, x[3], x[7], x[11], x[15]);
        Argon2._gb(v, x[0], x[5], x[10], x[15]);
        Argon2._gb(v, x[1], x[6], x[11], x[12]);
        Argon2._gb(v, x[2], x[7], x[8],  x[13]);
        Argon2._gb(v, x[3], x[4], x[9],  x[14]);
        }

    // The compression G (RFC 9106 §3.5) of the blocks at prev and ref into
    // next; with xor, the result is XORed into next's old contents (passes
    // after the first).
    static void _fill(secret: u64* prev, secret: u64* ref, secret: u64* next, bool xor) : constantTime
        {
        secret: u64 r[128];
        secret: u64 t[128];
        u32 x[16];
        for (u32 i = 0; i < 128; i++)
            {
            r[i] = ref[i] ^ prev[i];
            t[i] = r[i];
            }
        if (xor)
            for (u32 i = 0; i < 128; i++)
                t[i] = t[i] ^ next[i];
        // Rows: registers 8i .. 8i+7, two words each.
        for (u32 i = 0; i < 8; i++)
            {
            for (u32 k = 0; k < 16; k++)
                x[k] = 16 * i + k;
            Argon2._p(&r[0], &x[0]);
            }
        // Columns: register i of each row.
        for (u32 i = 0; i < 8; i++)
            {
            for (u32 k = 0; k < 8; k++)
                {
                x[2 * k] = 2 * i + 16 * k;
                x[2 * k + 1] = 2 * i + 16 * k + 1;
                }
            Argon2._p(&r[0], &x[0]);
            }
        for (u32 i = 0; i < 128; i++)
            next[i] = t[i] ^ r[i];
        Memory.wipe((pointer)&r[0], 1024);
        Memory.wipe((pointer)&t[0], 1024);
        }

    // The next block of pseudo-random addresses (data-independent indexing).
    static void _addresses(u64* addr, u64* input, u64* zero)
        {
        input[6] = input[6] + 1;
        Argon2._fill(zero, input, addr, false);
        Argon2._fill(zero, addr, addr, false);
        }

    // Bytes 0..1023 of block b as 128 little-endian words, and back.
    static void _loadBlock(secret: u64* b, secret: u8* p) : constantTime
        {
        for (u32 i = 0; i < 128; i++)
            {
            secret: u64 w = 0;
            for (u32 k = 0; k < 8; k++)
                w = w | ((u64)p[i * 8 + k] << (8 * k));
            b[i] = w;
            }
        }

    static void _storeBlock(secret: u8* p, secret: u64* b) : constantTime
        {
        for (u32 i = 0; i < 128; i++)
            for (u32 k = 0; k < 8; k++)
                p[i * 8 + k] = (u8)(b[i] >> (8 * k));
        }

    // The full form: type ARGON2_D, ARGON2_I or ARGON2_ID; t passes over
    // mKiB KiB of memory in p lanes; an optional secret key (keyLen 0, key
    // may be null) and associated data (adLen 0, ad may be null). outLen
    // bytes of tag into out. False, and nothing written, when a parameter is
    // out of range: outLen below 4, salt below 8 bytes, t below 1, p not in
    // 1 .. 2^24 - 1, mKiB below 8 * p, or type unknown.
    static bool hash(secret: u8* out, u32 outLen, u32 type,
                     secret: u8* pwd, u32 pwdLen, u8* salt, u32 saltLen,
                     secret: u8* key, u32 keyLen, u8* ad, u32 adLen,
                     u32 t, u32 mKiB, u32 p)
        {
        if (outLen < 4 || saltLen < 8 || t < 1 || p < 1 || p > 0xffffff || type > ARGON2_ID)
            return false;
        if ((u64)mKiB < (u64)8 * (u64)p)
            return false;
        // H0 (RFC 9106 §3.2).
        secret: u8 h0[72];
        Blake2b* b = new Blake2b();
        b.start(64, (u8*)0, 0);
        Argon2._put32(b, p);
        Argon2._put32(b, outLen);
        Argon2._put32(b, mKiB);
        Argon2._put32(b, t);
        Argon2._put32(b, 0x13);
        Argon2._put32(b, type);
        Argon2._put32(b, pwdLen);
        b.update(pwd, pwdLen);
        Argon2._put32(b, saltLen);
        b.update(salt, saltLen);
        Argon2._put32(b, keyLen);
        b.update(key, keyLen);
        Argon2._put32(b, adLen);
        b.update(ad, adLen);
        b.finish(&h0[0]);

        u32 segment = mKiB / (4 * p);
        u32 lane = segment * 4;
        u64 blocks = (u64)lane * (u64)p;
        secret: u64* mem = new u64[blocks * 128];
        secret: u8 bytes[1024];

        // The first two blocks of each lane.
        for (u32 l = 0; l < p; l++)
            {
            for (u32 j = 0; j < 2; j++)
                {
                Argon2._le32(&h0[64], j);
                Argon2._le32(&h0[68], l);
                Argon2._hprime(&bytes[0], 1024, &h0[0], 72);
                Argon2._loadBlock(mem + ((u64)l * lane + j) * 128, &bytes[0]);
                }
            }

        u64 addr[128];
        u64 input[128];
        u64 zero[128];
        for (u32 i = 0; i < 128; i++)
            zero[i] = 0;
        for (u32 pass = 0; pass < t; pass++)
            for (u32 slice = 0; slice < 4; slice++)
                for (u32 l = 0; l < p; l++)
                    {
                    bool independent = type == ARGON2_I || (type == ARGON2_ID && pass == 0 && slice < 2);
                    if (independent)
                        {
                        for (u32 i = 0; i < 128; i++)
                            input[i] = 0;
                        input[0] = (u64)pass;
                        input[1] = (u64)l;
                        input[2] = (u64)slice;
                        input[3] = blocks;
                        input[4] = (u64)t;
                        input[5] = (u64)type;
                        }
                    u32 first = 0;
                    if (pass == 0 && slice == 0)
                        {
                        first = 2;
                        if (independent)
                            Argon2._addresses(&addr[0], &input[0], &zero[0]);
                        }
                    for (u32 i = first; i < segment; i++)
                        {
                        u32 col = slice * segment + i;
                        u64 cur = (u64)l * lane + col;
                        u64 prev = col == 0 ? cur + lane - 1 : cur - 1;
                        u64 rnd = 0;
                        if (independent)
                            {
                            if (i % 128 == 0)
                                Argon2._addresses(&addr[0], &input[0], &zero[0]);
                            rnd = addr[i % 128];
                            }
                        else
                            // Argon2d's and Argon2id's second half: the block
                            // to read comes from the previous block's first
                            // word (RFC 9106 §3.4.1.2), by design.
                            rnd = declassify(mem[prev * 128]);
                        u32 refLane = (u32)((rnd >> 32) % (u64)p);
                        if (pass == 0 && slice == 0)
                            refLane = l;
                        bool same = refLane == l;
                        // The reference area (RFC 9106 §3.4.1.3).
                        u64 area = 0;
                        if (pass == 0)
                            {
                            if (slice == 0)
                                area = (u64)i - 1;
                            else if (same)
                                area = (u64)slice * segment + i - 1;
                            else
                                area = (u64)slice * segment - (i == 0 ? 1 : 0);
                            }
                        else
                            {
                            if (same)
                                area = (u64)lane - segment + i - 1;
                            else
                                area = (u64)lane - segment - (i == 0 ? 1 : 0);
                            }
                        u64 j1 = rnd & 0xffffffff;
                        u64 rel = (j1 * j1) >> 32;
                        rel = area - 1 - ((area * rel) >> 32);
                        u64 start = 0;
                        if (pass != 0 && slice != 3)
                            start = (u64)(slice + 1) * segment;
                        u64 refCol = (start + rel) % (u64)lane;
                        u64 ref = (u64)refLane * lane + refCol;
                        Argon2._fill(mem + prev * 128, mem + ref * 128, mem + cur * 128, pass > 0);
                        }
                    }

        // The XOR of the lanes' last blocks, then H' of it.
        secret: u64 c[128];
        for (u32 i = 0; i < 128; i++)
            c[i] = 0;
        for (u32 l = 0; l < p; l++)
            {
            u64 last = ((u64)l * lane + lane - 1) * 128;
            for (u32 i = 0; i < 128; i++)
                c[i] = c[i] ^ mem[last + i];
            }
        Argon2._storeBlock(&bytes[0], &c[0]);
        Argon2._hprime(out, outLen, &bytes[0], 1024);

        Memory.wipe((pointer)mem, blocks * 1024);
        delete mem;
        Memory.wipe((pointer)&bytes[0], 1024);
        Memory.wipe((pointer)&c[0], 1024);
        Memory.wipe((pointer)&h0[0], 72);
        return true;
        }

    // Argon2id with no secret key or associated data: the usual call.
    static bool id(secret: u8* out, u32 outLen, secret: u8* pwd, u32 pwdLen, u8* salt, u32 saltLen,
                   u32 t, u32 mKiB, u32 p)
        {
        return Argon2.hash(out, outLen, ARGON2_ID, pwd, pwdLen, salt, saltLen, (u8*)0, 0, (u8*)0, 0, t, mKiB, p);
        }
    }
