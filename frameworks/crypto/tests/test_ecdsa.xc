// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_ecdsa.xc — HMAC-SHA-256 against RFC 4231, P-256 ECDSA against the
// RFC 6979 A.2.5 nonces and signatures and Project Wycheproof's
// ecdsa_secp256r1_sha256 suites (r || s, and DER), and sign/verify and DER
// round trips with generated keys.
//
// For every Wycheproof test: a valid signature must verify and an invalid
// one must not, whether it is refused by the DER parser or by verify. An
// acceptable one is counted and reported, not checked.
#import "TestUtil.xc"
#import "P256.xc"

void hmac(string key, string msg, string mac, string what)
    {
    T.check(T.same(HmacSha256.of(T.hexC(key), T.hexC(msg)), T.hexC(mac)), String.withCString(what));
    }

Data* text(string s) { return Data.withString(String.withCString(s)); }

// RFC 6979 A.2.5, with SHA-256: the nonce k, then r || s.
void rfc6979(P256PrivateKey* key, P256PublicKey* pub, string msg, string k, string sig)
    {
    Data* m = text(msg);
    Data* digest = Sha256.of(m.bytes(), m.length());
    secret: u8 kb[32];
    secret: Data* xb = key.secretBytes();
    P256.nonce(&kb[0], xb.bytes(), digest.bytes());
    Data* want = T.hexC(k);
    bool same = true;
    for (u32 i = 0; i < 32; i++)
        if (declassify(kb[i]) != want.byteAt(i))
            same = false;
    T.check(same, String.withFormat("RFC 6979 A.2.5 k, \"%s\"", msg));
    Data* s = key.sign(m);
    T.check(T.same(s, T.hexC(sig)), String.withFormat("RFC 6979 A.2.5 signature, \"%s\"", msg));
    T.check(T.same(key.signDigest(digest), s), String.withFormat("signDigest, \"%s\"", msg));
    T.check(pub.verify(s, m), String.withFormat("RFC 6979 A.2.5 verifies, \"%s\"", msg));
    T.check(pub.verifyDigest(s, digest), String.withFormat("verifyDigest, \"%s\"", msg));
    }

void suite(string file, bool der)
    {
    Map* root = (Map* ?)T.load(file);
    if (root == (Map*)0)
        return;
    Array* groups = (Array* ?)root.get(String.withCString("testGroups"));
    u32 seen = 0;
    u32 acceptable = 0;
    u32 acceptableVerified = 0;
    for (u32 g = 0; g < groups.count(); g++)
        {
        Map* grp = (Map* ?)groups.get(g);
        Map* pk = (Map* ?)grp.get(String.withCString("publicKey"));
        P256PublicKey* pub = P256PublicKey.withX963(T.hexOf(pk, "uncompressed"));
        Array* tests = (Array* ?)grp.get(String.withCString("tests"));
        for (u32 i = 0; i < tests.count(); i++)
            {
            Map* t = (Map* ?)tests.get(i);
            seen = seen + 1;
            T.check(pub != (P256PublicKey*)0, T.label("public key accepted", t));
            if (pub == (P256PublicKey*)0)
                continue;
            Data* sig = T.hexOf(t, "sig");
            Data* raw = der ? P256Signature.raw(sig) : sig;
            bool ok = raw != (Data*)0 && pub.verify(raw, T.hexOf(t, "msg"));
            String* result = T.str(t, "result");
            if (result.equals(String.withCString("valid")))
                {
                T.check(ok, T.label("verify", t));
                if (der)
                    T.check(T.same(P256Signature.der(raw), sig), T.label("DER round trip", t));
                }
            else if (result.equals(String.withCString("acceptable")))
                {
                acceptable = acceptable + 1;
                if (ok)
                    acceptableVerified = acceptableVerified + 1;
                }
            else
                T.check(!ok, T.label("verify refuses", t));
            }
        }
    Number* n = (Number* ?)root.get(String.withCString("numberOfTests"));
    T.check(n != (Number*)0 && (i64)seen == n.asI64(), String.withFormat("%s: every test read", file));
    Stdio.printf("  %s: %u tests, %u acceptable (%u of them verified)\n", file, seen, acceptable, acceptableVerified);
    }

// Every DER form refused that is not the one strict encoding.
void derStrict(void)
    {
    // r = 1, s = 0x80 (which takes a zero byte in front).
    Data* raw = Data.withLength(64);
    for (u32 i = 0; i < 64; i++)
        raw.setByteAt(i, 0);
    raw.setByteAt(31, 1);
    raw.setByteAt(63, 0x80);
    Data* d = P256Signature.der(raw);
    T.checkC(T.same(d, T.hexC("300702010102020080")), "DER of small r and s");
    T.checkC(T.same(P256Signature.raw(d), raw), "DER of small r and s, back");
    T.checkC(P256Signature.raw(T.hexC("30070201010202008000")) == (Data*)0, "a byte after the SEQUENCE");
    T.checkC(P256Signature.raw(T.hexC("30080201010202008000")) == (Data*)0, "a byte after the INTEGERs");
    T.checkC(P256Signature.raw(T.hexC("300602010102020080")) == (Data*)0, "SEQUENCE length too short");
    T.checkC(P256Signature.raw(T.hexC("30810702010102020080")) == (Data*)0, "long-form SEQUENCE length");
    T.checkC(P256Signature.raw(T.hexC("30080202000102020080")) == (Data*)0, "INTEGER with a needless zero byte");
    T.checkC(P256Signature.raw(T.hexC("3006020101020180")) == (Data*)0, "negative INTEGER");
    T.checkC(P256Signature.raw(T.hexC("3006020101020001")) == (Data*)0, "empty INTEGER");
    T.checkC(P256Signature.raw(T.hexC("300703010102020080")) == (Data*)0, "wrong tag");
    T.checkC(P256Signature.raw(T.hexC("310702010102020080")) == (Data*)0, "SET instead of SEQUENCE");
    T.checkC(P256Signature.raw(T.hexC("30080206010203040506")) == (Data*)0, "one INTEGER only");
    Data* big = T.hexC("3026022101");
    for (u32 i = 0; i < 32; i++)
        big.appendByte(0x11);
    big.append(T.hexC("020101"));
    T.checkC(P256Signature.raw(big) == (Data*)0, "INTEGER of 33 bytes");
    T.checkC(P256Signature.der(Data.withLength(63)) == (Data*)0, "der of 63 bytes refused");
    T.checkC(P256Signature.raw((Data*)0) == (Data*)0, "raw of null");
    }

i32 main(void)
    {
    // RFC 4231 §4.2 to §4.5, §4.7 and §4.8 (test cases 1 to 4, 6 and 7):
    // HMAC-SHA-256.
    hmac("0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b", "4869205468657265",
         "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7", "RFC 4231 test case 1");
    hmac("4a656665", "7768617420646f2079612077616e7420666f72206e6f7468696e673f",
         "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843", "RFC 4231 test case 2");
    hmac("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
         "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
         "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe", "RFC 4231 test case 3");
    hmac("0102030405060708090a0b0c0d0e0f10111213141516171819",
         "cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd",
         "82558a389a443c0ea4cc819899f2083a85f0faa3e578f8077a2e3ff46729665b", "RFC 4231 test case 4");
    String* aa131 = new String();
    for (u32 i = 0; i < 131; i++)
        aa131.appendCString("aa");
    T.check(T.same(HmacSha256.of(T.hex(aa131), text("Test Using Larger Than Block-Size Key - Hash Key First")),
                   T.hexC("60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54")), String.withCString("RFC 4231 test case 6"));
    T.check(T.same(HmacSha256.of(T.hex(aa131), text("This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm.")),
                   T.hexC("9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2")), String.withCString("RFC 4231 test case 7"));
    // The streaming form, a byte at a time, agrees with the one-call form.
    Data* k7 = T.hex(aa131);
    Data* m7 = text("This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm.");
    HmacSha256* h = new HmacSha256();
    h.start(k7.bytes(), k7.length());
    for (u32 i = 0; i < m7.length(); i++)
        h.update(m7.bytes() + i, 1);
    u8 mac[32];
    h.finish(&mac[0]);
    T.checkC(T.sameBytes(&mac[0], T.hexC("9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2")), "HMAC a byte at a time");

    // RFC 6979 A.2.5: the P-256 key pair, then SHA-256 with "sample" and "test".
    Data* x = T.hexC("c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721");
    P256PrivateKey* key = P256PrivateKey.withSecret(x);
    P256PublicKey* pub = key.publicKey();
    rfc6979(key, pub, "sample", "a6e3c57dd01abe90086538398355dd4c3b17aa873382b0f24d6129493d8aad60",
            "efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8");
    rfc6979(key, pub, "test", "d16b6ae827f17175e040871a1c7ec3500192c4c92677336ec2537acaee0008e0",
            "f1abb023518351cd71d881567b1ea663ed3efcf6c5132b354f28d3b0b7d38367019f4113742a2b14bd25926b49c649155f267e60d3814b4c0cc84250e46f0083");

    // Wrong lengths and r or s out of range are refused.
    Data* m = text("sample");
    Data* s = key.sign(m);
    T.checkC(!pub.verify(Data.withBytes(s.bytes(), 63), m), "a 63-byte signature is refused");
    Data* s65 = Data.withData(s);
    s65.appendByte(0);
    T.checkC(!pub.verify(s65, m), "a 65-byte signature is refused");
    T.checkC(!pub.verify((Data*)0, m), "a null signature is refused");
    T.checkC(!pub.verifyDigest(s, Data.withLength(31)), "a 31-byte digest is refused");
    T.checkC(key.signDigest(Data.withLength(31)) == (Data*)0, "signDigest refuses a 31-byte digest");
    Data* n = T.hexC("ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551");
    Data* zero = Data.withLength(32);
    for (u32 i = 0; i < 32; i++)
        zero.setByteAt(i, 0);
    Data* rn = Data.withData(n);
    rn.append(s.subdata(32, 32));
    T.checkC(!pub.verify(rn, m), "r = n is refused");
    Data* r0 = Data.withData(zero);
    r0.append(s.subdata(32, 32));
    T.checkC(!pub.verify(r0, m), "r = 0 is refused");
    Data* sn = s.subdata(0, 32);
    sn.append(n);
    T.checkC(!pub.verify(sn, m), "s = n is refused");
    Data* s0 = s.subdata(0, 32);
    s0.append(zero);
    T.checkC(!pub.verify(s0, m), "s = 0 is refused");

    // A digest of 0 or n is e = 0, so u1 = 0 and verify has only u2 Q;
    // both reduce to the same seed, so they sign alike. 2^256 - 1 is e
    // reduced by one subtraction of n.
    Data* s00 = key.signDigest(zero);
    T.checkC(s00 != (Data*)0 && pub.verifyDigest(s00, zero), "a zero digest signs and verifies");
    T.checkC(T.same(key.signDigest(n), s00) && pub.verifyDigest(s00, n), "a digest of n is the zero digest");
    Data* ff = T.hexC("ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff");
    Data* ffr = T.hexC("00000000ffffffff00000000000000004319055258e8617b0c46353d039cdaae");
    Data* sff = key.signDigest(ff);
    T.checkC(pub.verifyDigest(sff, ff) && pub.verifyDigest(sff, ffr) && T.same(key.signDigest(ffr), sff), "a digest above n is reduced");
    T.checkC(!pub.verifyDigest(s00, ff), "another digest refuses it");

    // Generated keys: round trips, the same signature each time, and a
    // flipped bit anywhere in the signature or the message refused.
    for (u32 v = 0; v < 3; v++)
        {
        P256PrivateKey* a = P256PrivateKey.generate();
        P256PublicKey* pa = P256PublicKey.withX963(a.publicKey().x963());
        T.checkC(a != (P256PrivateKey*)0 && pa != (P256PublicKey*)0, "generate");
        Data* msg = text("attack at dawn");
        msg.appendByte((u8)v);
        Data* sig = a.sign(msg);
        T.checkC(sig != (Data*)0 && sig.length() == 64, "signature is 64 bytes");
        T.checkC(pa.verify(sig, msg), "round trip");
        T.checkC(T.same(a.sign(msg), sig), "signing is deterministic");
        T.checkC(!pub.verify(sig, msg), "another key refuses it");
        T.checkC(T.same(P256Signature.raw(P256Signature.der(sig)), sig), "DER round trip");
        bool allRefused = true;
        for (u32 i = 0; i < 512; i++)
            {
            Data* b = Data.withData(sig);
            b.setByteAt(i / 8, b.byteAt(i / 8) ^ (u8)(1 << (i % 8)));
            if (pa.verify(b, msg))
                allRefused = false;
            }
        T.checkC(allRefused, "every flipped signature bit refused");
        allRefused = true;
        for (u32 i = 0; i < msg.length() * 8; i++)
            {
            Data* b = Data.withData(msg);
            b.setByteAt(i / 8, b.byteAt(i / 8) ^ (u8)(1 << (i % 8)));
            if (pa.verify(sig, b))
                allRefused = false;
            }
        T.checkC(allRefused, "every flipped message bit refused");
        Data* empty = Data.withLength(0);
        T.checkC(pa.verify(a.sign(empty), empty), "an empty message round trip");
        }
    T.checkC(key.sign((Data*)0) == (Data*)0, "sign refuses a null message");

    derStrict();
    suite("wycheproof/ecdsa_secp256r1_sha256_p1363_test.json", false);
    suite("wycheproof/ecdsa_secp256r1_sha256_test.json", true);
    return T.done("ecdsa");
    }
