// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_xwing.xc — X-Wing (ML-KEM-768 + X25519, draft-connolly-cfrg-xwing-kem-10)
// against the draft's Appendix C test vectors: deterministic key generation,
// derandomized encapsulation and decapsulation, plus round trips and the
// null-on-bad-input paths.
#import "TestUtil.xc"
#import "MlKem.xc"

void vectors(void)
    {
    Map* f = (Map* ?)T.load("xwing-draft-10.json");
    if (f == (Map*)0)
        return;
    Array* tests = (Array* ?)f.get(String.withCString("tests"));
    for (u32 i = 0; i < tests.count(); i++)
        {
        Map* t = (Map* ?)tests.get(i);
        String* tag = String.withFormat("xwing #%u", i);
        XWingPrivateKey* k = XWingPrivateKey.withSecret(T.hexOf(t, "seed"));
        T.check(k != (XWingPrivateKey*)0, tag);
        if (k == (XWingPrivateKey*)0)
            continue;
        T.check(T.same(k.publicKey().bytes(), T.hexOf(t, "pk")), String.withFormat("xwing #%u pk", i));
        Data* seed = k.secretBytes();
        T.check(T.same(seed, T.hexOf(t, "seed")), String.withFormat("xwing #%u sk", i));
        XWingPublicKey* pk = XWingPublicKey.withBytes(T.hexOf(t, "pk"));
        T.check(pk != (XWingPublicKey*)0, String.withFormat("xwing #%u key", i));
        if (pk == (XWingPublicKey*)0)
            continue;
        XWingEncapsulation* e = XWing.encapsulateWithRandom(pk, T.hexOf(t, "eseed"));
        T.check(e != (XWingEncapsulation*)0, String.withFormat("xwing #%u encaps", i));
        if (e == (XWingEncapsulation*)0)
            continue;
        T.check(T.same(e.ciphertext(), T.hexOf(t, "ct")), String.withFormat("xwing #%u ct", i));
        Data* ss = e.sharedSecret();
        T.check(T.same(ss, T.hexOf(t, "ss")), String.withFormat("xwing #%u ss", i));
        Data* ss2 = k.decapsulate(T.hexOf(t, "ct"));
        T.check(T.same(ss2, T.hexOf(t, "ss")), String.withFormat("xwing #%u decaps", i));
        }
    Number* n = (Number* ?)f.get(String.withCString("numberOfTests"));
    T.check(n == (Number*)0 || tests.count() == (u32)n.asI64(), "xwing-draft-10.json: every test read");
    }

void behavior(void)
    {
    XWingPrivateKey* k = XWingPrivateKey.generate();
    T.check(k != (XWingPrivateKey*)0, "generate");
    if (k == (XWingPrivateKey*)0)
        return;
    XWingPublicKey* pk = k.publicKey();
    T.check(pk.bytes().length() == 1216, "pk length");
    XWingEncapsulation* e = XWing.encapsulate(pk);
    T.check(e != (XWingEncapsulation*)0, "encapsulate");
    if (e == (XWingEncapsulation*)0)
        return;
    Data* ct = e.ciphertext();
    T.check(ct.length() == 1120, "ct length");
    Data* ss = e.sharedSecret();
    Data* ss2 = k.decapsulate(ct);
    T.check(declassify(ss != (Data*)0 && ss2 != (Data*)0 && ss.length() == 32 && T.same(ss, ss2)), "round trip");

    // The public key and seed survive their encodings.
    XWingPublicKey* pk2 = XWingPublicKey.withBytes(pk.bytes());
    T.check(pk2 != (XWingPublicKey*)0 && T.same(pk2.bytes(), pk.bytes()), "public key encoding");
    Data* seed = k.secretBytes();
    T.check(declassify(seed.length()) == 32 && XWingPrivateKey.withSecret(seed) != (XWingPrivateKey*)0, "seed encoding");

    // A tampered ciphertext changes the shared secret, in both halves.
    Data* bad = Data.withBytes(ct.bytes(), 1120);
    bad.setByteAt((u32)10, (u8)(bad.byteAt((u32)10) ^ (u8)1));
    Data* badSs = k.decapsulate(bad);
    T.check(declassify(badSs != (Data*)0 && !T.same(badSs, ss)), "tampered ML-KEM half");
    Data* bad2 = Data.withBytes(ct.bytes(), 1120);
    bad2.setByteAt((u32)1110, (u8)(bad2.byteAt((u32)1110) ^ (u8)1));
    Data* badSs2 = k.decapsulate(bad2);
    T.check(declassify(badSs2 != (Data*)0 && !T.same(badSs2, ss) && !T.same(badSs2, badSs)), "tampered X25519 half");

    // Bad inputs return null.
    T.check(XWingPublicKey.withBytes(Data.withBytes(pk.bytes().bytes(), 1215)) == (XWingPublicKey*)0, "short pk refused");
    Data* badPk = Data.withBytes(pk.bytes().bytes(), 1216);
    badPk.setByteAt((u32)0, (u8)0xff);
    badPk.setByteAt((u32)1, (u8)0xff);
    badPk.setByteAt((u32)2, (u8)0xff);
    T.check(XWingPublicKey.withBytes(badPk) == (XWingPublicKey*)0, "bad ML-KEM coefficient refused");
    T.check(XWingPublicKey.withBytes((Data*)0) == (XWingPublicKey*)0, "null pk refused");
    T.check(XWingPrivateKey.withSecret(Data.withBytes(seed.bytes(), 31)) == (XWingPrivateKey*)0, "short seed refused");
    T.check(XWingPrivateKey.withSecret((Data*)0) == (XWingPrivateKey*)0, "null seed refused");
    T.check(declassify(k.decapsulate(Data.withBytes(ct.bytes(), 1119)) == (Data*)0), "short ct refused");
    T.check(declassify(k.decapsulate((Data*)0) == (Data*)0), "null ct refused");
    T.check(XWing.encapsulate((XWingPublicKey*)0) == (XWingEncapsulation*)0, "null pk encapsulates to null");
    T.check(XWing.encapsulateWithRandom(pk, Data.withBytes(ct.bytes(), 63)) == (XWingEncapsulation*)0, "short eseed refused");
    }

i32 main(void)
    {
    vectors();
    behavior();
    return T.done("xwing");
    }
