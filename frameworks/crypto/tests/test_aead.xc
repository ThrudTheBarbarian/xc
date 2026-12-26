// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_aead.xc — ChaChaPoly and XChaChaPoly against RFC 8439 A.5 and
// Project Wycheproof's chacha20_poly1305 and xchacha20_poly1305 suites, and
// seal/open round trips with generated nonces.
//
// For every Wycheproof test: a valid one must seal to its ct || tag and open
// to its msg; an invalid one (changed tag or ciphertext, or a nonce of the
// wrong size) must not open. A nonce of the wrong size is refused by
// sealWithNonce too.
#import "TestUtil.xc"
#import "ChaChaPoly.xc"

void suite(string file, bool x)
    {
    Map* root = (Map* ?)T.load(file);
    if (root == (Map*)0)
        return;
    Array* groups = (Array* ?)root.get(String.withCString("testGroups"));
    u32 seen = 0;
    for (u32 g = 0; g < groups.count(); g++)
        {
        Map* grp = (Map* ?)groups.get(g);
        Array* tests = (Array* ?)grp.get(String.withCString("tests"));
        for (u32 i = 0; i < tests.count(); i++)
            {
            Map* t = (Map* ?)tests.get(i);
            seen = seen + 1;
            SymmetricKey* key = SymmetricKey.withSecret(T.hexOf(t, "key"));
            Data* iv = T.hexOf(t, "iv");
            Data* aad = T.hexOf(t, "aad");
            Data* msg = T.hexOf(t, "msg");
            Data* box = T.hexOf(t, "ct");
            box.append(T.hexOf(t, "tag"));
            bool valid = T.str(t, "result").equals(String.withCString("valid"));
            Data* opened = x ? XChaChaPoly.openWithNonce(key, iv, box, aad) : ChaChaPoly.openWithNonce(key, iv, box, aad);
            Data* sealed = x ? XChaChaPoly.sealWithNonce(key, iv, msg, aad) : ChaChaPoly.sealWithNonce(key, iv, msg, aad);
            if (valid)
                {
                T.check(T.same(opened, msg), T.label(x ? "xchacha open" : "chacha open", t));
                T.check(T.same(sealed, box), T.label(x ? "xchacha seal" : "chacha seal", t));
                }
            else
                {
                T.check(declassify(opened == (Data*)0), T.label(x ? "xchacha refuses" : "chacha refuses", t));
                u32 want = x ? 24 : 12;
                if (iv.length() != want)
                    T.check(sealed == (Data*)0, T.label(x ? "xchacha nonce size" : "chacha nonce size", t));
                }
            }
        }
    Number* n = (Number* ?)root.get(String.withCString("numberOfTests"));
    T.check(n != (Number*)0 && (i64)seen == n.asI64(), String.withFormat("%s: every test read", file));
    }

i32 main(void)
    {
    // RFC 8439 A.5: decrypt and check.
    Array* all = (Array* ?)T.load("rfc8439-appendix-a.json");
    if (all != (Array*)0)
        {
        Map* t = (Map* ?)all.get(all.count() - 1);
        T.checkC(T.str(t, "section").equals(String.withCString("A.5")), "A.5 is the last test");
        SymmetricKey* key = SymmetricKey.withSecret(T.hexOf(t, "The ChaCha20 Key"));
        Data* box = T.hexOf(t, "Ciphertext");
        box.append(T.hexOf(t, "Received Tag"));
        Data* pt = ChaChaPoly.openWithNonce(key, T.hexOf(t, "The nonce"), box, T.hexOf(t, "The AAD"));
        T.checkC(T.same(pt, T.hexOf(t, "Plaintext")), "RFC 8439 A.5");
        }

    suite("wycheproof/chacha20_poly1305_test.json", false);
    suite("wycheproof/xchacha20_poly1305_test.json", true);

    // Generated nonces: round trips, a changed byte anywhere refused, and two
    // seals of one message differ.
    SymmetricKey* k = SymmetricKey.generate(32);
    T.checkC(k != (SymmetricKey*)0, "generate(32)");
    Data* msg = Data.withString(String.withCString("attack at dawn"));
    Data* aad = Data.withString(String.withCString("header"));
    for (u32 v = 0; v < 2; v++)
        {
        bool x = v == 1;
        Data* box = x ? XChaChaPoly.seal(k, msg, aad) : ChaChaPoly.seal(k, msg, aad);
        Data* box2 = x ? XChaChaPoly.seal(k, msg, aad) : ChaChaPoly.seal(k, msg, aad);
        u32 nl = x ? 24 : 12;
        T.checkC(box != (Data*)0 && box.length() == nl + msg.length() + 16, x ? "xchacha box length" : "chacha box length");
        T.checkC(!T.same(box, box2), x ? "xchacha nonces differ" : "chacha nonces differ");
        Data* back = x ? XChaChaPoly.open(k, box, aad) : ChaChaPoly.open(k, box, aad);
        T.checkC(T.same(back, msg), x ? "xchacha round trip" : "chacha round trip");
        bool allRefused = true;
        for (u32 i = 0; i < box.length(); i++)
            {
            Data* bad = Data.withData(box);
            bad.setByteAt(i, bad.byteAt(i) ^ 1);
            Data* r = x ? XChaChaPoly.open(k, bad, aad) : ChaChaPoly.open(k, bad, aad);
            if (declassify(r != (Data*)0))
                allRefused = false;
            }
        T.checkC(allRefused, x ? "xchacha: every changed byte refused" : "chacha: every changed byte refused");
        Data* wrongAad = Data.withString(String.withCString("headex"));
        T.checkC(declassify((x ? XChaChaPoly.open(k, box, wrongAad) : ChaChaPoly.open(k, box, wrongAad)) == (Data*)0),
                 x ? "xchacha: other aad refused" : "chacha: other aad refused");
        T.checkC(declassify((x ? XChaChaPoly.open(k, box, (Data*)0) : ChaChaPoly.open(k, box, (Data*)0)) == (Data*)0),
                 x ? "xchacha: missing aad refused" : "chacha: missing aad refused");
        }
    T.checkC(ChaChaPoly.seal(SymmetricKey.generate(16), msg, (Data*)0) == (Data*)0, "a 16-byte key is refused");
    return T.done("aead");
    }
