// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_mlkem.xc — ML-KEM-768 (FIPS 203) against NIST's ACVP vectors
// (ML-KEM-keyGen-FIPS203 and ML-KEM-encapDecap-FIPS203, parameter set
// ML-KEM-768: key generation, encapsulation, decapsulation and the §7.2 and
// §7.3 key checks), plus round trips, implicit rejection of tampered
// ciphertexts and the null-on-bad-input paths.
#import "TestUtil.xc"
#import "MlKem.xc"

void vectors(void)
    {
    Map* f = (Map* ?)T.load("acvp-mlkem.json");
    if (f == (Map*)0)
        return;
    u32 seen = 0;

    Array* kg = (Array* ?)f.get(String.withCString("keyGen"));
    for (u32 i = 0; i < kg.count(); i++)
        {
        Map* t = (Map* ?)kg.get(i);
        seen = seen + 1;
        MlKem768PrivateKey* k = MlKem768PrivateKey.withSeeds(T.hexOf(t, "d"), T.hexOf(t, "z"));
        T.check(k != (MlKem768PrivateKey*)0, T.label("keyGen", t));
        if (k == (MlKem768PrivateKey*)0)
            continue;
        T.check(T.same(k.publicKey().bytes(), T.hexOf(t, "ek")), T.label("keyGen ek", t));
        Data* dk = k.secretBytes();
        T.check(T.same(dk, T.hexOf(t, "dk")), T.label("keyGen dk", t));
        T.check(T.same(k.encapsulationKey(), T.hexOf(t, "ek")), T.label("keyGen encapsulationKey", t));
        }

    Array* en = (Array* ?)f.get(String.withCString("encapsulation"));
    for (u32 i = 0; i < en.count(); i++)
        {
        Map* t = (Map* ?)en.get(i);
        seen = seen + 1;
        MlKem768PublicKey* pk = MlKem768PublicKey.withBytes(T.hexOf(t, "ek"));
        T.check(pk != (MlKem768PublicKey*)0, T.label("encapsulation key", t));
        if (pk == (MlKem768PublicKey*)0)
            continue;
        MlKem768Encapsulation* e = MlKem768.encapsulateWithRandom(pk, T.hexOf(t, "m"));
        T.check(e != (MlKem768Encapsulation*)0, T.label("encapsulation", t));
        if (e == (MlKem768Encapsulation*)0)
            continue;
        T.check(T.same(e.ciphertext(), T.hexOf(t, "c")), T.label("encapsulation c", t));
        Data* ss = e.sharedSecret();
        T.check(T.same(ss, T.hexOf(t, "k")), T.label("encapsulation k", t));
        }

    Array* de = (Array* ?)f.get(String.withCString("decapsulation"));
    for (u32 i = 0; i < de.count(); i++)
        {
        Map* t = (Map* ?)de.get(i);
        seen = seen + 1;
        MlKem768PrivateKey* k = MlKem768PrivateKey.withSecret(T.hexOf(t, "dk"));
        T.check(k != (MlKem768PrivateKey*)0, T.label("decapsulation key", t));
        if (k == (MlKem768PrivateKey*)0)
            continue;
        Data* ss = k.decapsulate(T.hexOf(t, "c"));
        T.check(T.same(ss, T.hexOf(t, "k")), T.label("decapsulation k", t));
        }

    Array* dc = (Array* ?)f.get(String.withCString("decapsulationKeyCheck"));
    for (u32 i = 0; i < dc.count(); i++)
        {
        Map* t = (Map* ?)dc.get(i);
        seen = seen + 1;
        bool ok = MlKem768PrivateKey.withSecret(T.hexOf(t, "dk")) != (MlKem768PrivateKey*)0;
        bool want = T.num(t, "valid") == (i64)1;
        T.check(ok == want, T.label("decapsulationKeyCheck", t));
        }

    Array* ec = (Array* ?)f.get(String.withCString("encapsulationKeyCheck"));
    for (u32 i = 0; i < ec.count(); i++)
        {
        Map* t = (Map* ?)ec.get(i);
        seen = seen + 1;
        bool ok = MlKem768PublicKey.withBytes(T.hexOf(t, "ek")) != (MlKem768PublicKey*)0;
        bool want = T.num(t, "valid") == (i64)1;
        T.check(ok == want, T.label("encapsulationKeyCheck", t));
        }

    Number* n = (Number* ?)f.get(String.withCString("numberOfTests"));
    T.check(n != (Number*)0 && (i64)seen == n.asI64(), "acvp-mlkem.json: every test read");
    }

void behavior(void)
    {
    // A round trip through the high-level API.
    MlKem768PrivateKey* k = MlKem768PrivateKey.generate();
    T.check(k != (MlKem768PrivateKey*)0, "generate");
    if (k == (MlKem768PrivateKey*)0)
        return;
    MlKem768PublicKey* pk = k.publicKey();
    Data* ek = pk.bytes();
    T.check(ek.length() == 1184, "ek length");
    MlKem768Encapsulation* e = MlKem768.encapsulate(pk);
    T.check(e != (MlKem768Encapsulation*)0, "encapsulate");
    if (e == (MlKem768Encapsulation*)0)
        return;
    Data* ct = e.ciphertext();
    T.check(ct.length() == 1088, "ct length");
    Data* ss = e.sharedSecret();
    Data* ss2 = k.decapsulate(ct);
    T.check(declassify(ss != (Data*)0 && ss2 != (Data*)0 && ss.length() == 32 && T.same(ss, ss2)), "round trip");

    // The public key survives its encoding, and the decapsulation key's
    // bytes rebuild the same key.
    MlKem768PublicKey* pk2 = MlKem768PublicKey.withBytes(ek);
    T.check(pk2 != (MlKem768PublicKey*)0 && T.same(pk2.bytes(), ek), "public key encoding");
    Data* dk = k.secretBytes();
    T.check(declassify(dk.length()) == 2400, "dk length");
    MlKem768PrivateKey* k2 = MlKem768PrivateKey.withSecret(dk);
    T.check(k2 != (MlKem768PrivateKey*)0 && T.same(k2.publicKey().bytes(), ek), "private key encoding");
    if (k2 != (MlKem768PrivateKey*)0)
        T.check(T.same(k2.decapsulate(ct), ss), "rebuilt key decapsulates");

    // A tampered ciphertext never errors: the implicit-rejection secret is
    // deterministic and differs from the real one, and two tampered
    // ciphertexts get different secrets.
    Data* bad = Data.withBytes(ct.bytes(), 1088);
    bad.setByteAt((u32)100, (u8)(bad.byteAt((u32)100) ^ (u8)1));
    Data* badSs = k.decapsulate(bad);
    T.check(declassify(badSs != (Data*)0 && !T.same(badSs, ss)), "tampered ciphertext rejected");
    T.check(T.same(k.decapsulate(bad), badSs), "implicit rejection deterministic");
    Data* bad2 = Data.withBytes(ct.bytes(), 1088);
    bad2.setByteAt((u32)1079, (u8)(bad2.byteAt((u32)1079) ^ (u8)0x80));
    Data* badSs2 = k.decapsulate(bad2);
    T.check(declassify(badSs2 != (Data*)0 && !T.same(badSs2, ss) && !T.same(badSs2, badSs)), "different tamper, different secret");

    // A decapsulation key whose stored H(ek) does not match is refused.
    Data* badDk = Data.withBytes(dk.bytes(), 2400);
    badDk.setByteAt((u32)2336, (u8)(badDk.byteAt((u32)2336) ^ (u8)1));
    T.check(MlKem768PrivateKey.withSecret(badDk) == (MlKem768PrivateKey*)0, "bad dk hash refused");
    T.check(MlKem768PrivateKey.withSecret(Data.withBytes(dk.bytes(), 2399)) == (MlKem768PrivateKey*)0, "short dk refused");
    T.check(MlKem768PrivateKey.withSecret((Data*)0) == (MlKem768PrivateKey*)0, "null dk refused");

    // An encapsulation key with a coefficient at or above q is refused.
    Data* badEk = Data.withBytes(ek.bytes(), 1184);
    badEk.setByteAt((u32)0, (u8)0xff);
    badEk.setByteAt((u32)1, (u8)0xff);
    badEk.setByteAt((u32)2, (u8)0xff);
    T.check(MlKem768PublicKey.withBytes(badEk) == (MlKem768PublicKey*)0, "bad ek coefficient refused");
    T.check(MlKem768PublicKey.withBytes(Data.withBytes(ek.bytes(), 1183)) == (MlKem768PublicKey*)0, "short ek refused");
    T.check(MlKem768PublicKey.withBytes((Data*)0) == (MlKem768PublicKey*)0, "null ek refused");

    // Bad lengths and nulls return null.
    T.check(declassify(k.decapsulate(Data.withBytes(ct.bytes(), 1087)) == (Data*)0), "short ct refused");
    T.check(declassify(k.decapsulate((Data*)0) == (Data*)0), "null ct refused");
    T.check(MlKem768.encapsulate((MlKem768PublicKey*)0) == (MlKem768Encapsulation*)0, "null key encapsulates to null");
    T.check(MlKem768.encapsulateWithRandom(pk, Data.withBytes(ct.bytes(), 31)) == (MlKem768Encapsulation*)0, "short randomness refused");
    T.check(MlKem768PrivateKey.withSeeds(Data.withBytes(ct.bytes(), 31), Data.withBytes(ct.bytes(), 32)) == (MlKem768PrivateKey*)0, "short seed refused");
    }

i32 main(void)
    {
    vectors();
    behavior();
    return T.done("mlkem");
    }
