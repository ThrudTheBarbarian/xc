// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_blake3.xc — BLAKE3 against the BLAKE3 team's test vectors (every
// input length in test_vectors.json, in the hash, keyed_hash and derive_key
// modes, with the extended output and its 32-byte prefix), then each input,
// and a longer one, fed to the incremental form in pieces split at
// pseudo-random points.
#import "TestUtil.xc"
#import "Blake3.xc"

u32 _seed = 0x9e3779b9;

// A pseudo-random number below n (xorshift32; the same points every run).
u32 nextBelow(u32 n)
    {
    _seed = _seed ^ (_seed << 13);
    _seed = _seed ^ (_seed >> 17);
    _seed = _seed ^ (_seed << 5);
    return _seed % n;
    }

// The vectors' input: 0, 1, ..., 250, repeated.
Data* input(u32 n)
    {
    Data* d = Data.withLength(n);
    u8* p = d.bytes();
    for (u32 i = 0; i < n; i++) : serial
        p[i] = (u8)(i % 251);
    return d;
    }

// b fed with msg in pieces split at pseudo-random points: mostly short
// pieces, some over a chunk, so every path through update() is taken.
void feed(Blake3* b, Data* msg)
    {
    u32 at = 0;
    while (at < msg.length())
        {
        u32 r = nextBelow(4);
        u32 k = r == 0 ? nextBelow(8) : (r == 1 ? nextBelow(200) : (r == 2 ? nextBelow(1100) : nextBelow(9000)));
        if (k > msg.length() - at)
            k = msg.length() - at;
        b.update(msg.bytes() + at, k);
        at = at + k;
        }
    }

i32 main(void)
    {
    Map* f = (Map* ?)T.load("blake3-test-vectors.json");
    if (f == (Map*)0)
        return T.done("blake3");
    String* keyText = T.str(f, "key");
    String* context = T.str(f, "context_string");
    u8* key = keyText.cString();
    T.checkC(keyText.byteLength() == 32, "the key is 32 bytes");
    Array* cases = (Array* ?)f.get(String.withCString("cases"));
    T.checkC(cases.count() == 35, "35 cases");
    for (u32 i = 0; i < cases.count(); i++)
        {
        Map* t = (Map* ?)cases.get(i);
        u32 n = (u32)T.num(t, "input_len");
        Data* msg = input(n);
        Data* h = T.hexOf(t, "hash");
        Data* kh = T.hexOf(t, "keyed_hash");
        Data* dk = T.hexOf(t, "derive_key");
        u32 xl = h.length();

        T.check(T.same(Blake3.hash(msg.bytes(), n, xl), h), String.withFormat("hash, %u bytes", n));
        T.check(T.same(Blake3.hash(msg.bytes(), n), h.subdata(0, 32)), String.withFormat("hash/32, %u bytes", n));
        T.check(T.same(Blake3.keyedHash(key, msg.bytes(), n, xl), kh), String.withFormat("keyed_hash, %u bytes", n));
        T.check(T.same(Blake3.keyedHash(key, msg.bytes(), n), kh.subdata(0, 32)), String.withFormat("keyed_hash/32, %u bytes", n));
        T.check(T.same(Blake3.deriveKey(context, msg.bytes(), n, xl), dk), String.withFormat("derive_key, %u bytes", n));
        T.check(T.same(Blake3.deriveKey(context, msg.bytes(), n, 32), dk.subdata(0, 32)), String.withFormat("derive_key/32, %u bytes", n));

        // The incremental form, in pieces; finalize twice, and once more
        // after an empty update.
        Blake3* b = new Blake3();
        feed(b, msg);
        T.check(T.same(b.finalize(xl), h), String.withFormat("incremental hash, %u bytes", n));
        b.update(msg.bytes(), 0);
        T.check(T.same(b.finalize(7), h.subdata(0, 7)), String.withFormat("incremental hash again, %u bytes", n));
        Blake3* k = new Blake3();
        k.initKeyed(key);
        feed(k, msg);
        T.check(T.same(k.finalize(xl), kh), String.withFormat("incremental keyed_hash, %u bytes", n));
        Blake3* d = new Blake3();
        d.initDerive(context);
        feed(d, msg);
        T.check(T.same(d.finalize(xl), dk), String.withFormat("incremental derive_key, %u bytes", n));
        // One object reused: init() starts it over.
        k.init();
        k.update(msg.bytes(), n);
        T.check(T.same(k.finalize(32), h.subdata(0, 32)), String.withFormat("reused object, %u bytes", n));
        }

    // Longer inputs, through the several-chunks-at-once path, split at
    // random points against one call; output past one 64-byte block.
    u32 lens[6];
    lens[0] = 1 << 20; lens[1] = (1 << 20) + 1; lens[2] = (1 << 20) - 1;
    lens[3] = 3 * 1024 * 17 + 5; lens[4] = 64 * 1024; lens[5] = 2500000;
    for (u32 j = 0; j < 6; j++)
        {
        Data* msg = input(lens[j]);
        Data* one = Blake3.hash(msg.bytes(), msg.length(), 200);
        for (u32 r = 0; r < 3; r++)
            {
            Blake3* b = new Blake3();
            feed(b, msg);
            T.check(T.same(b.finalize(200), one), String.withFormat("%u bytes in pieces, round %u", msg.length(), r));
            }
        Blake3* k = new Blake3();
        k.initKeyed(key);
        feed(k, msg);
        T.check(T.same(k.finalize(64), Blake3.keyedHash(key, msg.bytes(), msg.length(), 64)),
                String.withFormat("%u bytes keyed, in pieces", msg.length()));
        }
    return T.done("blake3");
    }
