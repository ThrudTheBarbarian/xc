// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_p256.xc — P-256 Diffie-Hellman and its key types against Project
// Wycheproof's ecdh_secp256r1_ecpoint suite, the RFC 6979 A.2.5 key pair,
// the group order and the generator, and keys generated here.
//
// For every Wycheproof test: a valid one must give its shared secret; an
// invalid one must be refused, by withX963 or by sharedSecret returning
// null. An acceptable one (a compressed point, which this API does not
// take) may be refused, but a secret it gives must be the right one.
#import "TestUtil.xc"
#import "P256.xc"

string G = "046b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c2964fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5";

// A Wycheproof private key (an ASN.1 integer: 33 bytes with a leading zero,
// or fewer than 32) as 32 bytes, big-endian.
Data* scalar32(Data* d)
    {
    Data* out = Data.withLength(32);
    u8* o = out.bytes();
    for (u32 i = 0; i < 32; i++)
        o[i] = 0;
    u32 n = d.length();
    for (u32 i = 0; i < n && i < 32; i++)
        o[31 - i] = d.byteAt(n - 1 - i);
    return out;
    }

void wycheproof(void)
    {
    string file = "wycheproof/ecdh_secp256r1_ecpoint_test.json";
    Map* root = (Map* ?)T.load(file);
    if (root == (Map*)0)
        return;
    Array* groups = (Array* ?)root.get(String.withCString("testGroups"));
    u32 seen = 0;
    u32 acceptable = 0;
    u32 acceptableAgreed = 0;
    for (u32 g = 0; g < groups.count(); g++)
        {
        Array* tests = (Array* ?)((Map* ?)groups.get(g)).get(String.withCString("tests"));
        for (u32 i = 0; i < tests.count(); i++)
            {
            Map* t = (Map* ?)tests.get(i);
            seen = seen + 1;
            String* result = T.str(t, "result");
            P256PrivateKey* priv = P256PrivateKey.withSecret(scalar32(T.hexOf(t, "private")));
            T.check(priv != (P256PrivateKey*)0, T.label("private key accepted", t));
            if (priv == (P256PrivateKey*)0)
                continue;
            P256PublicKey* pub = P256PublicKey.withX963(T.hexOf(t, "public"));
            Data* shared = pub != (P256PublicKey*)0 ? priv.sharedSecret(pub) : (Data*)0;
            bool agreed = declassify(shared != (Data*)0);
            if (result.equals(String.withCString("valid")))
                T.check(T.same(shared, T.hexOf(t, "shared")), T.label("ecdh", t));
            else if (result.equals(String.withCString("acceptable")))
                {
                acceptable = acceptable + 1;
                if (agreed)
                    {
                    acceptableAgreed = acceptableAgreed + 1;
                    T.check(T.same(shared, T.hexOf(t, "shared")), T.label("ecdh (acceptable)", t));
                    }
                }
            else
                T.check(!agreed, T.label("ecdh refuses", t));
            }
        }
    Number* n = (Number* ?)root.get(String.withCString("numberOfTests"));
    T.check(n != (Number*)0 && (i64)seen == n.asI64(), String.withFormat("%s: every test read", file));
    Stdio.printf("  %u tests, %u acceptable (%u of them agreed)\n", seen, acceptable, acceptableAgreed);
    }

i32 main(void)
    {
    Data* g = T.hexC(G);
    Data* n = T.hexC("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551");
    Data* nm1 = T.hexC("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632550");
    Data* one = T.hexC("0000000000000000000000000000000000000000000000000000000000000001");
    Data* zero = Data.withLength(32);
    for (u32 i = 0; i < 32; i++)
        zero.setByteAt(i, 0);
    u8 out[65];

    // The generator and the group order, through both multiplications.
    T.checkC(P256.isPoint(g.bytes()), "G is on the curve");
    T.checkC(P256.mulGen(&out[0], one.bytes()) && T.sameBytes(&out[0], g), "1 * G (fixed base)");
    T.checkC(P256.mul(&out[0], g.bytes(), one.bytes()) && T.sameBytes(&out[0], g), "1 * G (variable base)");
    T.checkC(!P256.mulGen(&out[0], n.bytes()), "n * G is infinity (fixed base)");
    T.checkC(!P256.mul(&out[0], g.bytes(), n.bytes()), "n * G is infinity (variable base)");
    // (n - 1) * G = -G = (Gx, p - Gy).
    Data* minusG = T.hexC("046b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296b01cbd1c01e58065711814b583f061e9d431cca994cea1313449bf97c840ae0a");
    T.checkC(P256.mulGen(&out[0], nm1.bytes()) && T.sameBytes(&out[0], minusG), "(n - 1) * G (fixed base)");
    T.checkC(P256.mul(&out[0], g.bytes(), nm1.bytes()) && T.sameBytes(&out[0], minusG), "(n - 1) * G (variable base)");

    // RFC 6979 A.2.5: the P-256 key pair.
    Data* x = T.hexC("c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721");
    Data* u = T.hexC("0460fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb67903fe1008b8bc99a41ae9e95628bc64f2f1b20c2d7e9f5177a3c294d4462299");
    P256PrivateKey* k = P256PrivateKey.withSecret(x);
    T.checkC(k != (P256PrivateKey*)0 && T.same(k.publicKey().x963(), u), "RFC 6979 A.2.5 public key");
    T.checkC(P256.mul(&out[0], g.bytes(), x.bytes()) && T.sameBytes(&out[0], u), "RFC 6979 A.2.5 public key (variable base)");
    T.checkC(T.same(k.secretBytes(), x), "secretBytes round trip");

    // Scalars outside 1 to n - 1 are refused.
    T.checkC(P256PrivateKey.withSecret(zero) == (P256PrivateKey*)0, "a zero scalar is refused");
    T.checkC(P256PrivateKey.withSecret(n) == (P256PrivateKey*)0, "n is refused");
    T.checkC(P256PrivateKey.withSecret(T.hexC("ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")) == (P256PrivateKey*)0, "2^256 - 1 is refused");
    T.checkC(P256PrivateKey.withSecret(nm1) != (P256PrivateKey*)0, "n - 1 is accepted");
    T.checkC(P256PrivateKey.withSecret(one) != (P256PrivateKey*)0, "1 is accepted");
    T.checkC(P256PrivateKey.withSecret(T.hexC("0102")) == (P256PrivateKey*)0, "a short private key is refused");

    // Points that are not on the curve, or not encoded as 65 bytes.
    T.checkC(P256PublicKey.withX963(g) != (P256PublicKey*)0, "G is accepted");
    T.checkC(P256PublicKey.withX963(T.hexC("00")) == (P256PublicKey*)0, "the infinity encoding is refused");
    Data* z65 = Data.withLength(65);
    for (u32 i = 0; i < 65; i++)
        z65.setByteAt(i, 0);
    z65.setByteAt(0, 4);
    T.checkC(P256PublicKey.withX963(z65) == (P256PublicKey*)0, "(0, 0) is refused");
    Data* bad = Data.withData(g);
    bad.setByteAt(64, bad.byteAt(64) ^ 1);
    T.checkC(P256PublicKey.withX963(bad) == (P256PublicKey*)0, "a point off the curve is refused");
    Data* tag = Data.withData(g);
    tag.setByteAt(0, 6);
    T.checkC(P256PublicKey.withX963(tag) == (P256PublicKey*)0, "a hybrid encoding is refused");
    // (0, Y) is on the curve; (p, Y) is the same point with X out of range.
    Data* x0 = T.hexC("04000000000000000000000000000000000000000000000000000000000000000066485c780e2f83d72433bd5d84a06bb6541c2af31dae871728bf856a174f93f4");
    Data* xp = T.hexC("04ffffffff00000001000000000000000000000000ffffffffffffffffffffffff66485c780e2f83d72433bd5d84a06bb6541c2af31dae871728bf856a174f93f4");
    T.checkC(P256PublicKey.withX963(x0) != (P256PublicKey*)0, "(0, Y) is accepted");
    T.checkC(P256PublicKey.withX963(xp) == (P256PublicKey*)0, "X >= p is refused");
    Data* yp = Data.withData(x0);
    Data* pp = T.hexC("ffffffff00000001000000000000000000000000ffffffffffffffffffffffff");
    for (u32 i = 0; i < 32; i++)
        yp.setByteAt(33 + i, pp.byteAt(i));
    T.checkC(P256PublicKey.withX963(yp) == (P256PublicKey*)0, "Y = p is refused");
    T.checkC(P256PublicKey.withX963(Data.withBytes(g.bytes(), 64)) == (P256PublicKey*)0, "a short point is refused");

    // Fresh keys agree with each other.
    P256PrivateKey* a = P256PrivateKey.generate();
    P256PrivateKey* b = P256PrivateKey.generate();
    T.checkC(a != (P256PrivateKey*)0 && b != (P256PrivateKey*)0, "generate");
    P256PublicKey* pa = P256PublicKey.withX963(a.publicKey().x963());
    P256PublicKey* pb = P256PublicKey.withX963(b.publicKey().x963());
    T.checkC(pa != (P256PublicKey*)0 && pb != (P256PublicKey*)0, "generated public keys are on the curve");
    Data* sab = a.sharedSecret(pb);
    T.checkC(declassify(sab != (Data*)0 && sab.length() == 32), "shared secret is 32 bytes");
    T.checkC(T.same(sab, b.sharedSecret(pa)), "generated keys agree");
    T.checkC(!T.same(sab, a.sharedSecret(pa)), "another peer, another secret");

    wycheproof();
    return T.done("p256");
    }
