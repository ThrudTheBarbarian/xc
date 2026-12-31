// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_sha3.xc — SHA3-256, SHA3-512, SHAKE128 and SHAKE256 against NIST's
// ACVP FIPS 202 vectors (SHA3-256-2.0, SHA3-512-2.0, SHAKE-128-FIPS202 and
// SHAKE-256-FIPS202 AFT tests with byte-aligned inputs), and the published
// FIPS 202 examples for the empty string and "abc".
#import "TestUtil.xc"
#import "Sha3.xc"

i32 main(void)
    {
    // FIPS 202 published examples: SHA3-256 and SHA3-512 of "" and "abc",
    // SHAKE128("") 32 bytes, SHAKE256("") 64 bytes.
    T.checkC(Sha3.hex((u8*)"", (u32)0).equals(String.withCString("a7ffc6f8bf1ed76651c14756a061d662f580ff4de43b49fa82d80a4b80f8434a")),
             "SHA3-256 empty");
    T.checkC(Sha3.hex((u8*)"abc", (u32)3).equals(String.withCString("3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532")),
             "SHA3-256 abc");
    T.check(T.same(Sha3.of512((u8*)"abc", (u32)3),
                   T.hexC("b751850b1a57168a5693cd924b6b096e08f621827444f70d884f5d0240d2712e10e116e9192af3c91a7ec57647e3934057340b4cf408d5a56592f8274eec53f0")),
            "SHA3-512 abc");
    Data* x = Data.withLength((u32)32);
    Sha3.shake128(x.bytes(), (u32)32, (u8*)"", (u32)0);
    T.check(T.same(x, T.hexC("7f9c2ba4e88f827d616045507605853ed73b8093f6efbc88eb1a6eacfa66ef26")), "SHAKE128 empty 32");
    Data* y = Data.withLength((u32)64);
    Sha3.shake256(y.bytes(), (u32)64, (u8*)"", (u32)0);
    T.check(T.same(y, T.hexC("46b9dd2b0ba88d13233b3feb743eeb243fcd52ea62b81b82b50c27646ed5762fd75dc4ddd8c0f200cb05019d67b592f6fc821c49479ab48640292eacb3b7c4be")),
            "SHAKE256 empty 64");

    Map* f = (Map* ?)T.load("acvp-sha3.json");
    if (f == (Map*)0)
        return T.done("sha3");
    u32 seen = 0;

    Array* s256 = (Array* ?)f.get(String.withCString("sha3_256"));
    for (u32 i = 0; i < s256.count(); i++)
        {
        Map* t = (Map* ?)s256.get(i);
        seen = seen + 1;
        Data* m = T.hexOf(t, "msg");
        T.check(T.same(Sha3.of(m.bytes(), m.length()), T.hexOf(t, "md")), String.withFormat("SHA3-256 #%u", i));
        T.check(Sha3.hex(m.bytes(), m.length()).equals(T.str(t, "md").lowercased()), String.withFormat("SHA3-256 hex #%u", i));
        }

    Array* s512 = (Array* ?)f.get(String.withCString("sha3_512"));
    for (u32 i = 0; i < s512.count(); i++)
        {
        Map* t = (Map* ?)s512.get(i);
        seen = seen + 1;
        Data* m = T.hexOf(t, "msg");
        T.check(T.same(Sha3.of512(m.bytes(), m.length()), T.hexOf(t, "md")), String.withFormat("SHA3-512 #%u", i));
        u8 out[64];
        Sha3.sha3_512(&out[0], m.bytes(), m.length());
        T.check(T.sameBytes(&out[0], T.hexOf(t, "md")), String.withFormat("SHA3-512 into #%u", i));
        }

    Array* k128 = (Array* ?)f.get(String.withCString("shake128"));
    for (u32 i = 0; i < k128.count(); i++)
        {
        Map* t = (Map* ?)k128.get(i);
        seen = seen + 1;
        Data* m = T.hexOf(t, "msg");
        u32 outLen = (u32)T.num(t, "outLen");
        Data* out = Data.withLength(outLen);
        Sha3.shake128(out.bytes(), outLen, m.bytes(), m.length());
        T.check(T.same(out, T.hexOf(t, "md")), String.withFormat("SHAKE128 #%u", i));
        }

    Array* k256 = (Array* ?)f.get(String.withCString("shake256"));
    for (u32 i = 0; i < k256.count(); i++)
        {
        Map* t = (Map* ?)k256.get(i);
        seen = seen + 1;
        Data* m = T.hexOf(t, "msg");
        u32 outLen = (u32)T.num(t, "outLen");
        Data* out = Data.withLength(outLen);
        Sha3.shake256(out.bytes(), outLen, m.bytes(), m.length());
        T.check(T.same(out, T.hexOf(t, "md")), String.withFormat("SHAKE256 #%u", i));
        }

    Number* n = (Number* ?)f.get(String.withCString("numberOfTests"));
    T.check(n != (Number*)0 && (i64)seen == n.asI64(), "acvp-sha3.json: every test read");
    return T.done("sha3");
    }
