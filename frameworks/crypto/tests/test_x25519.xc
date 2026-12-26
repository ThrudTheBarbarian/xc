// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_x25519.xc — X25519 and its key types against RFC 7748 (§5.2 single
// and iterated vectors, §6.1 Diffie-Hellman) and Project Wycheproof's x25519
// suite. Every Wycheproof test, valid or acceptable, must give its shared
// value from the raw function; agree() must give the same, or null exactly
// when that value is all zero.
#import "TestUtil.xc"
#import "Keys.xc"

void one(string scalar, string u, string want, string what)
    {
    u8 out[32];
    X25519.scalarMult(&out[0], T.hexC(scalar).bytes(), T.hexC(u).bytes());
    T.checkC(T.sameBytes(&out[0], T.hexC(want)), what);
    }

void wycheproof(void)
    {
    Map* root = (Map* ?)T.load("wycheproof/x25519_test.json");
    if (root == (Map*)0)
        return;
    Array* groups = (Array* ?)root.get(String.withCString("testGroups"));
    u32 seen = 0;
    for (u32 g = 0; g < groups.count(); g++)
        {
        Array* tests = (Array* ?)((Map* ?)groups.get(g)).get(String.withCString("tests"));
        for (u32 i = 0; i < tests.count(); i++)
            {
            Map* t = (Map* ?)tests.get(i);
            seen = seen + 1;
            Data* priv = T.hexOf(t, "private");
            Data* pub = T.hexOf(t, "public");
            Data* shared = T.hexOf(t, "shared");
            u8 out[32];
            X25519.scalarMult(&out[0], priv.bytes(), pub.bytes());
            T.check(T.sameBytes(&out[0], shared), T.label("x25519", t));
            Data* agreed = X25519PrivateKey.withSecret(priv).agree(X25519PublicKey.withBytes(pub));
            if (X25519.isZero(shared.bytes()))
                T.check(declassify(agreed == (Data*)0), T.label("agree refuses a zero secret", t));
            else
                T.check(T.same(agreed, shared), T.label("agree", t));
            }
        }
    Number* n = (Number* ?)root.get(String.withCString("numberOfTests"));
    T.checkC(n != (Number*)0 && (i64)seen == n.asI64(), "x25519_test.json: every test read");
    }

i32 main(void)
    {
    // RFC 7748 §5.2.
    one("a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4",
        "e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c",
        "c3da55379de9c6908e94ea4df28d084f32eccf03491c71f754b4075577a28552", "RFC 7748 5.2 #1");
    one("4b66e9d4d1b4673c5ad22691957d6af5c11b6421e0ea01d42ca4169e7918ba0d",
        "e5210f12786811d3f4b7959d0538ae2c31dbe7106fc03c3efc4cd549c715a493",
        "95cbde9476e8907d7aade45cb4b873f88b595a68799fa152e6f8f7647aac7957", "RFC 7748 5.2 #2");

    // RFC 7748 §5.2, iterated: k = u = 9, then k, u = X25519(k, u), k.
    u8 k[32];
    u8 u[32];
    u8 r[32];
    for (u32 i = 0; i < 32; i++)
        {
        k[i] = 0;
        u[i] = 0;
        }
    k[0] = 9;
    u[0] = 9;
    for (u32 it = 1; it <= 1000; it++)
        {
        X25519.scalarMult(&r[0], &k[0], &u[0]);
        for (u32 i = 0; i < 32; i++)
            {
            u[i] = k[i];
            k[i] = r[i];
            }
        if (it == 1)
            T.checkC(T.sameBytes(&k[0], T.hexC("422c8e7a6227d7bca1350b3e2bb7279f7897b87bb6854b783c60e80311ae3079")), "RFC 7748 iterated x1");
        }
    T.checkC(T.sameBytes(&k[0], T.hexC("684cf59ba83309552800ef566f2f4d3c1c3887c49360e3875f2eb94d99532c51")), "RFC 7748 iterated x1000");

    // RFC 7748 §6.1, through the key types.
    X25519PrivateKey* alice = X25519PrivateKey.withSecret(T.hexC("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"));
    X25519PrivateKey* bob = X25519PrivateKey.withSecret(T.hexC("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb"));
    T.checkC(T.same(alice.publicKey().bytes(), T.hexC("8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a")), "RFC 7748 6.1 Alice's public key");
    T.checkC(T.same(bob.publicKey().bytes(), T.hexC("de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f")), "RFC 7748 6.1 Bob's public key");
    Data* want = T.hexC("4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742");
    T.checkC(T.same(alice.agree(bob.publicKey()), want), "RFC 7748 6.1 shared (Alice)");
    T.checkC(T.same(bob.agree(alice.publicKey()), want), "RFC 7748 6.1 shared (Bob)");
    T.checkC(T.same(alice.secretBytes(), T.hexC("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")), "secretBytes round trip");

    // Fresh keys agree with each other.
    X25519PrivateKey* a = X25519PrivateKey.generate();
    X25519PrivateKey* b = X25519PrivateKey.generate();
    T.checkC(a != (X25519PrivateKey*)0 && b != (X25519PrivateKey*)0, "generate");
    T.checkC(T.same(a.agree(b.publicKey()), b.agree(a.publicKey())), "generated keys agree");
    T.checkC(X25519PublicKey.withBytes(T.hexC("0102")) == (X25519PublicKey*)0, "a short public key is refused");
    T.checkC(X25519PrivateKey.withSecret(T.hexC("0102")) == (X25519PrivateKey*)0, "a short private key is refused");

    wycheproof();
    return T.done("x25519");
    }
