// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_ed25519.xc — Ed25519 against RFC 8032 §7.1 tests 1-3 (public keys and
// signatures, byte for byte) and Project Wycheproof's ed25519_test.json:
// every "valid" signature verifies and every "invalid" one is refused.
// Verification is strict (canonical encodings, S below L, no small-order
// points), so it also refuses Wycheproof's "acceptable" cases; the count is
// printed. Keys from the OS random source sign and verify.
#import "TestUtil.xc"
#import "Ed25519.xc"
#import "SecureRandom.xc"

void rfc(string seed, string msg, string pub, string sig, string what)
    {
    Data* sd = T.hexC(seed);
    Data* m = T.hexC(msg);
    Data* pk = Ed25519.publicKey(sd.bytes());
    T.checkC(T.same(pk, T.hexC(pub)), what);
    Data* s = Ed25519.sign(m.bytes(), m.length(), sd.bytes());
    T.checkC(T.same(s, T.hexC(sig)), what);
    T.checkC(Ed25519.verify(m.bytes(), m.length(), s.bytes(), pk.bytes()), what);
    }

i32 main(void)
    {
    rfc("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60", "",
        "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a",
        "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b",
        "RFC 8032 7.1 test 1");
    rfc("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb", "72",
        "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c",
        "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00",
        "RFC 8032 7.1 test 2");
    rfc("c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7", "af82",
        "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025",
        "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a",
        "RFC 8032 7.1 test 3");

    Map* f = (Map* ?)T.load("wycheproof/ed25519_test.json");
    u32 acceptable = 0;
    u32 refused = 0;
    if (f != (Map*)0)
        {
        Array* groups = (Array* ?)f.get(String.withCString("testGroups"));
        for (u32 g = 0; g < groups.count(); g++)
            {
            Map* grp = (Map* ?)groups.get(g);
            Map* key = (Map* ?)grp.get(String.withCString("publicKey"));
            Data* pk = T.hexOf(key, "pk");
            Array* tests = (Array* ?)grp.get(String.withCString("tests"));
            for (u32 i = 0; i < tests.count(); i++)
                {
                Map* t = (Map* ?)tests.get(i);
                Data* m = T.hexOf(t, "msg");
                Data* s = T.hexOf(t, "sig");
                String* res = T.str(t, "result");
                bool ok = pk.length() == 32 && s.length() == 64 && Ed25519.verify(m.bytes(), m.length(), s.bytes(), pk.bytes());
                if (res.equals(String.withCString("valid")))
                    T.check(ok, T.label("wycheproof valid", t));
                else if (res.equals(String.withCString("invalid")))
                    T.check(!ok, T.label("wycheproof invalid", t));
                else
                    {
                    acceptable = acceptable + 1;
                    if (!ok)
                        refused = refused + 1;
                    }
                }
            }
        }
    Stdio.printf("  wycheproof acceptable: %u, refused by strict verification: %u\n", acceptable, refused);

    // Random keys: sign, verify, and refuse a changed message.
    for (u32 k = 0; k < 8; k++)
        {
        Data* seed = SecureRandom.bytes(32);
        Data* m = SecureRandom.bytes(k * 37);
        Data* pk = Ed25519.publicKey(seed.bytes());
        Data* s = Ed25519.sign(m.bytes(), m.length(), seed.bytes());
        T.checkC(Ed25519.verify(m.bytes(), m.length(), s.bytes(), pk.bytes()), "random key signs and verifies");
        if (m.length() > 0)
            {
            m.bytes()[0] = m.bytes()[0] ^ 1;
            T.checkC(!Ed25519.verify(m.bytes(), m.length(), s.bytes(), pk.bytes()), "random key refuses a changed message");
            }
        }
    return T.done("ed25519");
    }
