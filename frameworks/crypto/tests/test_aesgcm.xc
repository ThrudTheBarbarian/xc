// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_aesgcm.xc — AES against FIPS 197 Appendix C, its byte key schedule
// (the hardware path's) against Appendix A, AES-GCM against Project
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

// FIPS 197 Appendix A: the whole expanded key, w[0] first.
void schedule(string k, u32 rounds, string w)
    {
    Data* key = T.hexC(k);
    u8 out[240];
    for (u32 i = 0; i < 240; i++)
        out[i] = 0xEE;
    u32 r = Aes.fipsSchedule(&out[0], key.bytes(), key.length());
    T.check(r == rounds, String.withFormat("FIPS 197 A, %u-bit key: rounds", key.length() * 8));
    u32 len = (rounds + 1) * 16;
    T.check(T.same(Data.withBytes(&out[0], len), T.hexC(w)), String.withFormat("FIPS 197 A, %u-bit key: schedule", key.length() * 8));
    T.check(len == 240 || out[len] == 0xEE, String.withFormat("FIPS 197 A, %u-bit key: nothing past it", key.length() * 8));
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
    schedule("2b7e151628aed2a6abf7158809cf4f3c", 10,
             "2b7e151628aed2a6abf7158809cf4f3ca0fafe1788542cb123a339392a6c7605f2c295f27a96b9435935807a7359f67f3d80477d4716fe3e1e237e446d7a883bef44a541a8525b7fb671253bdb0bad00d4d1c6f87c839d87caf2b8bc11f915bc6d88a37a110b3efddbf98641ca0093fd4e54f70e5f5fc9f384a64fb24ea6dc4fead27321b58dbad2312bf5607f8d292fac7766f319fadc2128d12941575c006ed014f9a8c9ee2589e13f0cc8b6630ca6");
    schedule("8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7b", 12,
             "8e73b0f7da0e6452c810f32b809079e562f8ead2522c6b7bfe0c91f72402f5a5ec12068e6c827f6b0e7a95b95c56fec24db7b4bd69b5411885a74796e92538fde75fad44bb095386485af05721efb14fa448f6d94d6dce24aa326360113b30e6a25e7ed583b1cf9a27f939436a94f767c0a69407d19da4e1ec1786eb6fa64971485f703222cb8755e26d135233f0b7b340beeb282f18a2596747d26b458c553ea7e1466c9411f1df821f750aad07d753ca4005388fcc5006282d166abc3ce7b5e98ba06f448c773c8ecc720401002202");
    schedule("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4", 14,
             "603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff49ba354118e6925afa51a8b5f2067fcdea8b09c1a93d194cdbe49846eb75d5b9ad59aecb85bf3c917fee94248de8ebe96b5a9328a2678a647983122292f6c79b3812c81addadf48ba24360af2fab8b46498c5bfc9bebd198e268c3ba709e0421468007bacb2df331696e939e46c518d80c814e20476a9fb8a5025c02d59c58239de1369676ccc5a71fa2563959674ee155886ca5d2e2f31d77e0af1fa27cf73c3749c47ab18501ddae2757e4f7401905acafaaae3e4d59b349adf6acebd10190dfe4890d1e6188d0b046df344706c631e");
    T.checkC(Aes.fipsSchedule(&k20[0], &k20[0], 20) == 0, "a 20-byte key has no schedule");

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
