// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_argon2.xc — Argon2d, Argon2i and Argon2id against RFC 9106 §5 (with
// a secret key and associated data) and cases from the reference
// implementation's argon2 tool: tags of 4 to 128 bytes (H' past 64), memory
// that is not a multiple of 4 * lanes, one to eight lanes, one to four passes.
// Out-of-range parameters are refused.
#import "TestUtil.xc"
#import "Argon2.xc"

i32 main(void)
    {
    Map* f = (Map* ?)T.load("argon2.json");
    if (f == (Map*)0)
        return T.done("argon2");
    Array* all = (Array* ?)f.get(String.withCString("tests"));
    for (u32 i = 0; i < all.count(); i++)
        {
        Map* t = (Map* ?)all.get(i);
        String* ty = T.str(t, "type");
        u32 type = ARGON2_ID;
        if (ty.equals(String.withCString("argon2d")))
            type = ARGON2_D;
        else if (ty.equals(String.withCString("argon2i")))
            type = ARGON2_I;
        Data* pwd = T.hexOf(t, "password");
        Data* salt = T.hexOf(t, "salt");
        Data* key = T.hexOf(t, "secret");
        Data* ad = T.hexOf(t, "ad");
        Data* tag = T.hexOf(t, "tag");
        Data* out = Data.withLength(tag.length());
        bool ok = Argon2.hash(out.bytes(), tag.length(), type, pwd.bytes(), pwd.length(), salt.bytes(), salt.length(),
                              key != (Data*)0 ? key.bytes() : (u8*)0, key != (Data*)0 ? key.length() : 0,
                              ad != (Data*)0 ? ad.bytes() : (u8*)0, ad != (Data*)0 ? ad.length() : 0,
                              (u32)T.num(t, "t"), (u32)T.num(t, "m"), (u32)T.num(t, "p"));
        String* what = String.withFormat("%s #%u (t=%lld m=%lld p=%lld, %u bytes)", ty.cString(), i,
                                         T.num(t, "t"), T.num(t, "m"), T.num(t, "p"), tag.length());
        T.check(ok && T.same(out, tag), what);
        }

    // The short form is Argon2id without a key or associated data.
    u8 a[32];
    u8 b[32];
    u8* pw = "password";
    u8* salt = "somesalt";
    T.checkC(Argon2.id(&a[0], 32, pw, 8, salt, 8, 2, 65, 3), "Argon2.id accepts");
    T.checkC(Argon2.hash(&b[0], 32, ARGON2_ID, pw, 8, salt, 8, (u8*)0, 0, (u8*)0, 0, 2, 65, 3), "Argon2.hash accepts");
    T.checkC(T.sameBytes(&a[0], Data.withBytes(&b[0], 32)), "Argon2.id is Argon2id");

    T.checkC(!Argon2.id(&a[0], 3, pw, 8, salt, 8, 1, 64, 1), "tag of 3 bytes refused");
    T.checkC(!Argon2.id(&a[0], 32, pw, 8, salt, 7, 1, 64, 1), "salt of 7 bytes refused");
    T.checkC(!Argon2.id(&a[0], 32, pw, 8, salt, 8, 0, 64, 1), "no passes refused");
    T.checkC(!Argon2.id(&a[0], 32, pw, 8, salt, 8, 1, 15, 2), "memory below 8 * lanes refused");
    T.checkC(!Argon2.id(&a[0], 32, pw, 8, salt, 8, 1, 64, 0), "no lanes refused");
    T.checkC(!Argon2.hash(&a[0], 32, 3, pw, 8, salt, 8, (u8*)0, 0, (u8*)0, 0, 1, 64, 1), "unknown type refused");
    return T.done("argon2");
    }
