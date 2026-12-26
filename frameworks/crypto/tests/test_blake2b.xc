// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_blake2b.xc — BLAKE2b against RFC 7693 Appendix A ("abc") and the
// BLAKE2 authors' 512 known answers (keyed and unkeyed, messages of 0 to 255
// bytes), each also fed in uneven pieces.
#import "TestUtil.xc"
#import "Blake2b.xc"

i32 main(void)
    {
    // RFC 7693 Appendix A: BLAKE2b-512("abc").
    u8 abc[3];
    abc[0] = 'a'; abc[1] = 'b'; abc[2] = 'c';
    u8 got[64];
    Blake2b.hash(&got[0], 64, &abc[0], 3);
    T.checkC(T.sameBytes(&got[0], T.hexC("ba80a53f981c4d0d6a2797b69f12f6e94c212f14685ac4b74b12bb6fdbffa2d17d87c5392aab792dc252d5de4533cc9518d38aa8dbf1925ab92386edd4009923")),
             "RFC 7693 Appendix A");

    Map* f = (Map* ?)T.load("blake2b-kat.json");
    if (f == (Map*)0)
        return T.done("blake2b");
    Array* all = (Array* ?)f.get(String.withCString("tests"));
    for (u32 i = 0; i < all.count(); i++)
        {
        Map* t = (Map* ?)all.get(i);
        Data* msg = T.hexOf(t, "in");
        Data* key = T.hexOf(t, "key");
        Data* out = T.hexOf(t, "out");
        String* what = String.withFormat("blake2b-kat #%u", i);
        Blake2b.mac(&got[0], out.length(), key.bytes(), key.length(), msg.bytes(), msg.length());
        T.check(T.sameBytes(&got[0], out), what);
        // The same message in pieces of 1, 3, 7, ... bytes.
        Blake2b* b = new Blake2b();
        b.start(out.length(), key.bytes(), key.length());
        u32 at = 0;
        u32 step = 1;
        while (at < msg.length())
            {
            u32 k = msg.length() - at;
            if (k > step)
                k = step;
            b.update(msg.bytes() + at, k);
            at = at + k;
            step = step * 2 + 1;
            }
        b.finish(&got[0]);
        T.check(T.sameBytes(&got[0], out), what);
        }

    // Lengths out of range are refused.
    Blake2b* bad = new Blake2b();
    T.checkC(!bad.start(0, (u8*)0, 0), "digest length 0 refused");
    T.checkC(!bad.start(65, (u8*)0, 0), "digest length 65 refused");
    T.checkC(!bad.start(32, &got[0], 65), "key length 65 refused");
    T.checkC(bad.start(1, (u8*)0, 0), "digest length 1 accepted");
    return T.done("blake2b");
    }
