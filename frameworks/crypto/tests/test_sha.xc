// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_sha.xc — SHA-1, SHA-256 and SHA-512 against NIST's CAVP byte-oriented
// vectors (every ShortMsg message, 0 to one block and a bit, and the first
// four LongMsg ones), FIPS 180-4's million 'a's for SHA-1, and the hex forms
// of SHA-1 and SHA-256.
#import "TestUtil.xc"
#import "Sha1.xc"
#import "Sha256.xc"
#import "Sha512.xc"

i32 main(void)
    {
    Map* f = (Map* ?)T.load("nist-sha.json");
    if (f == (Map*)0)
        return T.done("sha");
    Array* s1 = (Array* ?)f.get(String.withCString("sha1"));
    for (u32 i = 0; i < s1.count(); i++)
        {
        Map* t = (Map* ?)s1.get(i);
        Data* m = T.hexOf(t, "msg");
        T.check(T.same(Sha1.of(m.bytes(), m.length()), T.hexOf(t, "md")), String.withFormat("SHA-1 #%u", i));
        T.check(Sha1.hex(m.bytes(), m.length()).equals(T.str(t, "md")), String.withFormat("SHA-1 hex #%u", i));
        }
    Array* s2 = (Array* ?)f.get(String.withCString("sha256"));
    for (u32 i = 0; i < s2.count(); i++)
        {
        Map* t = (Map* ?)s2.get(i);
        Data* m = T.hexOf(t, "msg");
        T.check(T.same(Sha256.of(m.bytes(), m.length()), T.hexOf(t, "md")), String.withFormat("SHA-256 #%u", i));
        T.check(Sha256.hex(m.bytes(), m.length()).equals(T.str(t, "md")), String.withFormat("SHA-256 hex #%u", i));
        }
    Array* s5 = (Array* ?)f.get(String.withCString("sha512"));
    for (u32 i = 0; i < s5.count(); i++)
        {
        Map* t = (Map* ?)s5.get(i);
        Data* m = T.hexOf(t, "msg");
        T.check(T.same(Sha512.of(m.bytes(), m.length()), T.hexOf(t, "md")), String.withFormat("SHA-512 #%u", i));
        u8 out[64];
        Sha512.into(&out[0], m.bytes(), m.length());
        T.check(T.sameBytes(&out[0], T.hexOf(t, "md")), String.withFormat("SHA-512 into #%u", i));
        }
    // FIPS 180-4's long SHA-1 example: a million times 'a'.
    u8* million = new u8[1000000];
    for (u32 i = 0; i < (u32)1000000; i++)
        million[i] = (u8)'a';
    T.checkC(Sha1.hex(million, (u32)1000000).equals(String.withCString("34aa973cd4c4daa4f61eeb2bdbad27316534016f")), "SHA-1 of a million a's");
    delete million;
    return T.done("sha");
    }
