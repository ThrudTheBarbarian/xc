// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_aesgcm.xc — AES against FIPS 197 Appendix C, AES-GCM against Project
// Wycheproof's aes_gcm suite (128-, 192- and 256-bit keys, nonces of 1 to
// 257 bytes), and seal/open round trips with generated nonces.
//
// For every Wycheproof test: a valid one must seal to its ct || tag and open
// to its msg; an invalid one (changed tag, or an empty nonce) must not open,
// and an empty nonce is refused by sealWithNonce too.
#import "TestUtil.xc"
#import "AesGcm.xc"

void block(string k, string p, string c)
    {
    Data* key = T.hexC(k);
    u8 out[16];
    Aes* a = new Aes();
    T.checkC(a.start(key.bytes(), key.length()), "AES key accepted");
    a.encrypt(&out[0], T.hexC(p).bytes());
    T.check(T.same(Data.withBytes(&out[0], 16), T.hexC(c)), String.withFormat("FIPS 197 C, %u-bit key", key.length() * 8));
    }

void suite(string file)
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
            Data* opened = AesGcm.openWithNonce(key, iv, box, aad);
            Data* sealed = AesGcm.sealWithNonce(key, iv, msg, aad);
            if (valid)
                {
                T.check(T.same(opened, msg), T.label("gcm open", t));
                T.check(T.same(sealed, box), T.label("gcm seal", t));
                }
            else
                {
                T.check(declassify(opened == (Data*)0), T.label("gcm refuses", t));
                if (iv.length() == 0)
                    T.check(sealed == (Data*)0, T.label("gcm empty nonce", t));
                }
            }
        }
    Number* n = (Number* ?)root.get(String.withCString("numberOfTests"));
    T.check(n != (Number*)0 && (i64)seen == n.asI64(), String.withFormat("%s: every test read", file));
    }

i32 main(void)
    {
    block("000102030405060708090a0b0c0d0e0f", "00112233445566778899aabbccddeeff", "69c4e0d86a7b0430d8cdb78070b4c55a");
    block("000102030405060708090a0b0c0d0e0f1011121314151617", "00112233445566778899aabbccddeeff", "dda97ca4864cdfe06eaf70a0ec0d7191");
    block("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f", "00112233445566778899aabbccddeeff", "8ea2b7ca516745bfeafc49904b496089");
    Aes* bad = new Aes();
    u8 k20[20];
    T.checkC(!bad.start(&k20[0], 20), "a 20-byte AES key is refused");

    suite("wycheproof/aes_gcm_test.json");

    // Generated nonces: round trips for each key size, a changed byte
    // anywhere refused, and two seals of one message differ.
    Data* msg = Data.withString(String.withCString("attack at dawn, then again at dusk, twice"));
    Data* aad = Data.withString(String.withCString("header"));
    for (u32 v = 0; v < 3; v++)
        {
        u32 kl = 16 + 8 * v;
        SymmetricKey* k = SymmetricKey.generate(kl);
        Data* box = AesGcm.seal(k, msg, aad);
        Data* box2 = AesGcm.seal(k, msg, aad);
        T.check(box != (Data*)0 && box.length() == 12 + msg.length() + 16, String.withFormat("box length, %u-byte key", kl));
        T.check(!T.same(box, box2), String.withFormat("nonces differ, %u-byte key", kl));
        T.check(T.same(AesGcm.open(k, box, aad), msg), String.withFormat("round trip, %u-byte key", kl));
        bool allRefused = true;
        for (u32 i = 0; i < box.length(); i++)
            {
            Data* b = Data.withData(box);
            b.setByteAt(i, b.byteAt(i) ^ 1);
            if (declassify(AesGcm.open(k, b, aad) != (Data*)0))
                allRefused = false;
            }
        T.check(allRefused, String.withFormat("every changed byte refused, %u-byte key", kl));
        T.checkC(declassify(AesGcm.open(k, box, Data.withString(String.withCString("headex"))) == (Data*)0), "other aad refused");
        T.checkC(declassify(AesGcm.open(k, box, (Data*)0) == (Data*)0), "missing aad refused");
        }
    T.checkC(AesGcm.seal(SymmetricKey.generate(20), msg, (Data*)0) == (Data*)0, "a 20-byte key is refused");
    return T.done("aesgcm");
    }
