// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_chacha20.xc — ChaCha20, HChaCha20 and Poly1305 against RFC 8439
// Appendix A (A.1 block function, A.2 encryption, A.3 Poly1305, A.4 one-time
// key generation) and draft-irtf-cfrg-xchacha-03 §2.2.1 (HChaCha20).
#import "TestUtil.xc"
#import "ChaCha20.xc"
#import "Poly1305.xc"

void blockTests(Array* all)
    {
    for (u32 i = 0; i < all.count(); i++)
        {
        Map* t = (Map* ?)all.get(i);
        String* sec = T.str(t, "section");
        String* what = String.withFormat("RFC 8439 %s #%lld", sec.cString(), T.num(t, "number"));
        if (sec.equals(String.withCString("A.1")))
            {
            u8 ks[64];
            ChaCha20.block(&ks[0], T.hexOf(t, "Key").bytes(), (u32)T.num(t, "Block Counter"), T.hexOf(t, "Nonce").bytes());
            T.check(T.sameBytes(&ks[0], T.hexOf(t, "Keystream")), what);
            }
        else if (sec.equals(String.withCString("A.2")))
            {
            Data* pt = T.hexOf(t, "Plaintext");
            Data* out = Data.withLength(pt.length());
            ChaCha20.xor(T.hexOf(t, "Key").bytes(), T.hexOf(t, "Nonce").bytes(), (u32)T.num(t, "Initial Block Counter"),
                         pt.bytes(), out.bytes(), pt.length());
            T.check(T.same(out, T.hexOf(t, "Ciphertext")), what);
            // In place, and back again.
            ChaCha20.xor(T.hexOf(t, "Key").bytes(), T.hexOf(t, "Nonce").bytes(), (u32)T.num(t, "Initial Block Counter"),
                         out.bytes(), out.bytes(), out.length());
            T.check(T.same(out, pt), what);
            }
        else if (sec.equals(String.withCString("A.3")))
            {
            Data* key = T.hexOf(t, "One-time Poly1305 Key");
            Data* msg = T.hexOf(t, "Text to MAC");
            Data* tag = T.hexOf(t, "Tag");
            if (key == (Data*)0)
                {
                key = T.hexOf(t, "R");
                key.append(T.hexOf(t, "S"));
                msg = T.hexOf(t, "data");
                tag = T.hexOf(t, "tag");
                }
            u8 got[16];
            Poly1305.mac(&got[0], key.bytes(), msg.bytes(), msg.length());
            T.check(T.sameBytes(&got[0], tag), what);
            // The same message fed in uneven pieces.
            Poly1305* p = new Poly1305();
            p.start(key.bytes());
            u32 at = 0;
            u32 step = 1;
            while (at < msg.length())
                {
                u32 k = msg.length() - at;
                if (k > step)
                    k = step;
                p.update(msg.bytes() + at, k);
                at = at + k;
                step = step * 2 + 1;
                }
            p.finish(&got[0]);
            T.check(T.sameBytes(&got[0], tag), what);
            }
        else if (sec.equals(String.withCString("A.4")))
            {
            u8 ks[64];
            ChaCha20.block(&ks[0], T.hexOf(t, "The ChaCha20 Key").bytes(), 0, T.hexOf(t, "The nonce").bytes());
            T.check(T.sameBytes(&ks[0], T.hexOf(t, "Poly1305 one-time key")), what);
            }
        }
    }

i32 main(void)
    {
    Array* all = (Array* ?)T.load("rfc8439-appendix-a.json");
    if (all != (Array*)0)
        {
        T.checkC(all.count() == 23, "RFC 8439 Appendix A: 23 tests");
        blockTests(all);
        }

    // RFC 8439 §2.4.2: the sunscreen message.
    Data* key = T.hexC("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f");
    Data* nonce = T.hexC("000000000000004a00000000");
    Data* pt = Data.withString(String.withCString("Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it."));
    Data* ct = Data.withLength(pt.length());
    ChaCha20.xor(key.bytes(), nonce.bytes(), 1, pt.bytes(), ct.bytes(), pt.length());
    T.checkC(T.same(ct, T.hexC("6e2e359a2568f98041ba0728dd0d6981e97e7aec1d4360c20a27afccfd9fae0bf91b65c5524733ab8f593dabcd62b3571639d624e65152ab8f530c359f0861d807ca0dbf500d6a6156a38e088a22b65e52bc514d16ccf806818ce91ab77937365af90bbf74a35be6b40b8eedf2785e42874d")),
             "RFC 8439 2.4.2");

    // draft-irtf-cfrg-xchacha-03 §2.2.1: HChaCha20.
    u8 sub[32];
    ChaCha20.hchacha(&sub[0], key.bytes(), T.hexC("000000090000004a0000000031415927").bytes());
    T.checkC(T.sameBytes(&sub[0], T.hexC("82413b4227b27bfed30e42508a877d73a0f9e4d58a74a853c12ec41326d3ecdc")), "HChaCha20 2.2.1");

    return T.done("chacha20");
    }
