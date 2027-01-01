// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_multisig.xc — k-of-n Ed25519 multi-signature verification: the
// RFC 8032 §7.1 test 1 vector as a 1-of-1, keys and signatures from the
// RFC 8032 §7.1 seeds 1-3 (plus a random key), and the negative cases:
// wrong k, too few signatures, a bad signature, a swapped signature pair,
// duplicate keys and signatures, malformed keys and signatures, and
// truncated, oversized and null inputs.
#import "TestUtil.xc"
#import "Multisig.xc"
#import "SecureRandom.xc"

void place(Data* out, u32 width, u32 i, Data* x)
    {
    if (x == (Data*)0)
        return;
    u8* p = out.bytes();
    for (u32 j = (u32)0; j < width; j = j + (u32)1)
        p[i * width + j] = x.byteAt(j);
    }

Data* keysOf(u32 n, Data* a, Data* b, Data* c, Data* d)
    {
    Data* out = Data.withLength(32 * n);
    place(out, 32, 0, a);
    if (n > 1)
        place(out, 32, 1, b);
    if (n > 2)
        place(out, 32, 2, c);
    if (n > 3)
        place(out, 32, 3, d);
    return out;
    }

Data* sigsOf(u32 n, Data* a, Data* b, Data* c, Data* d)
    {
    Data* out = Data.withLength(64 * n);
    place(out, 64, 0, a);
    if (n > 1)
        place(out, 64, 1, b);
    if (n > 2)
        place(out, 64, 2, c);
    if (n > 3)
        place(out, 64, 3, d);
    return out;
    }

Data* flipped(Data* d, u32 at)
    {
    Data* out = Data.withBytes(d.bytes(), d.length());
    out.setByteAt(at, (u8)(out.byteAt(at) ^ (u8)1));
    return out;
    }

i32 main(void)
    {
    // RFC 8032 §7.1 seeds 1-3 (test_ed25519.xc has the same vectors).
    Data* seed1 = T.hexC("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60");
    Data* seed2 = T.hexC("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb");
    Data* seed3 = T.hexC("c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7");
    Data* k1 = Ed25519.publicKey(seed1.bytes());
    Data* k2 = Ed25519.publicKey(seed2.bytes());
    Data* k3 = Ed25519.publicKey(seed3.bytes());
    Data* m = Data.withBytes((u8*)"release manifest v1", (u32)19);
    Data* s1 = Ed25519.sign(m.bytes(), m.length(), seed1.bytes());
    Data* s2 = Ed25519.sign(m.bytes(), m.length(), seed2.bytes());
    Data* s3 = Ed25519.sign(m.bytes(), m.length(), seed3.bytes());

    // RFC 8032 §7.1 test 1, as a 1-of-1.
    Data* rfcKey = T.hexC("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a");
    Data* rfcSig = T.hexC("e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b");
    Data* empty = Data.withLength(0);
    T.check(Multisig.verifyData(empty, keysOf(1, rfcKey, (Data*)0, (Data*)0, (Data*)0), sigsOf(1, rfcSig, (Data*)0, (Data*)0, (Data*)0), 1), "RFC 8032 test 1 as 1-of-1");
    T.check(!Multisig.verifyData(empty, keysOf(1, rfcKey, (Data*)0, (Data*)0, (Data*)0), sigsOf(1, rfcSig, (Data*)0, (Data*)0, (Data*)0), 2), "k above n");
    T.check(Multisig.verifyData(m, keysOf(1, rfcKey, (Data*)0, (Data*)0, (Data*)0), sigsOf(1, rfcSig, (Data*)0, (Data*)0, (Data*)0), 1) == false, "RFC vector over another message");

    // 2-of-3: keys 1 and 3 signed, key 2's slot is empty.
    Data* keys3 = keysOf(3, k1, k2, k3, (Data*)0);
    Data* twoOfThree = sigsOf(3, s1, (Data*)0, s3, (Data*)0);
    T.check(Multisig.verifyData(m, keys3, twoOfThree, 2), "2-of-3 valid");
    T.check(Multisig.verifyData(m, keys3, twoOfThree, 1), "2-of-3 meets 1");
    T.check(!Multisig.verifyData(m, keys3, twoOfThree, 3), "2-of-3 below 3");
    T.check(!Multisig.verifyData(m, keys3, twoOfThree, 0), "k zero refused");
    T.check(!Multisig.verifyData(m, keys3, twoOfThree, 4), "k above n refused");
    T.check(!Multisig.verifyData(m, keys3, sigsOf(3, s1, (Data*)0, (Data*)0, (Data*)0), 2), "one of two needed signatures missing");
    T.check(!Multisig.verifyData(m, keys3, sigsOf(3, (Data*)0, (Data*)0, (Data*)0, (Data*)0), 1), "no signatures refused");

    // All three signed: meets k = 3 and k = 2.
    Data* all3 = sigsOf(3, s1, s2, s3, (Data*)0);
    T.check(Multisig.verifyData(m, keys3, all3, 3), "3-of-3 valid");
    T.check(Multisig.verifyData(m, keys3, all3, 2), "3 valid meets k 2");
    T.check(!Multisig.verifyData(m, keys3, all3, 4), "3-of-3 with k 4 refused");

    // Another message, and a signature with one bit changed.
    Data* other = Data.withBytes((u8*)"release manifest v2", (u32)19);
    T.check(!Multisig.verifyData(other, keys3, all3, 1), "wrong message refused");
    T.check(!Multisig.verifyData(m, keys3, sigsOf(3, flipped(s1, 0), (Data*)0, s3, (Data*)0), 2), "bad R byte refused");
    T.check(!Multisig.verifyData(m, keys3, sigsOf(3, flipped(s1, 63), (Data*)0, s3, (Data*)0), 2), "bad S byte refused");
    T.check(!Multisig.verifyData(m, keys3, sigsOf(3, s1, flipped(s2, 31), s3, (Data*)0), 2), "bad extra signature refused");
    T.check(!Multisig.verifyData(m, keys3, sigsOf(3, s1, s2, flipped(s3, 64 - 1), (Data*)0), 3), "one bad of three refused");

    // Swapped signatures no longer match their slots' keys.
    T.check(!Multisig.verifyData(m, keys3, sigsOf(3, s2, s1, s3, (Data*)0), 3), "swapped signatures refused");
    T.check(!Multisig.verifyData(m, keys3, sigsOf(3, s2, s1, s3, (Data*)0), 2), "swapped signatures refused at k 2");
    T.check(!Multisig.verifyData(m, keys3, sigsOf(3, s3, s2, s1, (Data*)0), 1), "reversed signatures refused");

    // Duplicate keys are refused, even in an unsigned slot.
    Data* dupKeys = keysOf(3, k1, k1, k3, (Data*)0);
    T.check(!Multisig.verifyData(m, dupKeys, twoOfThree, 2), "duplicate key refused");
    T.check(!Multisig.verifyData(m, keysOf(2, k1, k1, (Data*)0, (Data*)0), sigsOf(2, s1, (Data*)0, (Data*)0, (Data*)0), 1), "duplicate key with one signer refused");

    // Duplicate signatures are refused.
    Data* dupSigs = sigsOf(2, s1, s1, (Data*)0, (Data*)0);
    T.check(!Multisig.verifyData(m, keysOf(2, k1, k2, (Data*)0, (Data*)0), dupSigs, 1), "duplicate signature refused");
    T.check(!Multisig.verifyData(m, keysOf(2, k1, k2, (Data*)0, (Data*)0), dupSigs, 2), "duplicate signature refused at k 2");
    Data* dupValid = sigsOf(3, s1, (Data*)0, s1, (Data*)0);
    T.check(!Multisig.verifyData(m, keys3, dupValid, 1), "duplicate signature in another slot refused");

    // Malformed keys: zero, all 0xff, the identity, and non-canonical y = p.
    Data* zero32 = Data.withLength(32);
    Data* ff32 = Data.withLength(32);
    for (u32 i = (u32)0; i < (u32)32; i = i + (u32)1)
        ff32.setByteAt(i, (u8)0xff);
    Data* ident = Data.withLength(32);
    ident.setByteAt((u32)0, (u8)1);
    Data* yp = Data.withLength(32);
    yp.setByteAt((u32)0, (u8)0xed);
    for (u32 i = (u32)1; i < (u32)31; i = i + (u32)1)
        yp.setByteAt(i, (u8)0xff);
    yp.setByteAt((u32)31, (u8)0x7f);
    Data* badKeys[4];
    badKeys[0] = zero32;
    badKeys[1] = ff32;
    badKeys[2] = ident;
    badKeys[3] = yp;
    for (u32 b = (u32)0; b < (u32)4; b = b + (u32)1)
        {
        // In a signed slot and in an unsigned slot.
        T.check(!Multisig.verifyData(m, keysOf(2, badKeys[b], k2, (Data*)0, (Data*)0), sigsOf(2, s1, s2, (Data*)0, (Data*)0), 1), String.withFormat("malformed key %u signed", b));
        T.check(!Multisig.verifyData(m, keysOf(2, badKeys[b], k2, (Data*)0, (Data*)0), sigsOf(2, (Data*)0, s2, (Data*)0, (Data*)0), 1), String.withFormat("malformed key %u unsigned", b));
        }
    // Malformed signature bytes (not all zero, not a valid signature).
    Data* ff64 = Data.withLength(64);
    for (u32 i = (u32)0; i < (u32)64; i = i + (u32)1)
        ff64.setByteAt(i, (u8)0xff);
    T.check(!Multisig.verifyData(m, keysOf(1, k1, (Data*)0, (Data*)0, (Data*)0), sigsOf(1, ff64, (Data*)0, (Data*)0, (Data*)0), 1), "malformed signature refused");

    // Truncated, oversized and null inputs.
    T.check(!Multisig.verifyData(m, Data.withLength(0), sigsOf(1, s1, (Data*)0, (Data*)0, (Data*)0), 1), "empty keys refused");
    T.check(!Multisig.verifyData(m, Data.withBytes(k1.bytes(), 31), sigsOf(1, s1, (Data*)0, (Data*)0, (Data*)0), 1), "31-byte keys refused");
    T.check(!Multisig.verifyData(m, Data.withBytes(k1.bytes(), 33), sigsOf(1, s1, (Data*)0, (Data*)0, (Data*)0), 1), "33-byte keys refused");
    T.check(!Multisig.verifyData(m, keysOf(2, k1, k2, (Data*)0, (Data*)0), sigsOf(1, s1, (Data*)0, (Data*)0, (Data*)0), 1), "too few signature slots refused");
    T.check(!Multisig.verifyData(m, keysOf(1, k1, (Data*)0, (Data*)0, (Data*)0), sigsOf(2, s1, (Data*)0, (Data*)0, (Data*)0), 1), "too many signature slots refused");
    Data* longSigs = Data.withLength(65);
    T.check(!Multisig.verifyData(m, keysOf(1, k1, (Data*)0, (Data*)0, (Data*)0), longSigs, 1), "65-byte signature refused");
    T.check(!Multisig.verifyData(m, (Data*)0, twoOfThree, 2), "null keys refused");
    T.check(!Multisig.verifyData(m, keys3, (Data*)0, 2), "null signatures refused");
    T.check(!Multisig.verifyData((Data*)0, keys3, twoOfThree, 2), "null message refused");
    T.check(!Multisig.verify((u8*)0, (u32)0, keys3, twoOfThree, 2), "null raw message refused");
    T.check(Multisig.verify(m.bytes(), m.length(), keys3, twoOfThree, 2), "raw verify valid");
    // A 2-of-4 with signers 2 and 4, the fourth a fresh random key.
    u8 rseed[32];
    T.check(SecureRandom.fill(&rseed[0], 32), "random seed");
    Data* k4 = Ed25519.publicKey(&rseed[0]);
    Data* s4r = Ed25519.sign(m.bytes(), m.length(), &rseed[0]);
    Data* keys4r = keysOf(4, k1, k2, k3, k4);
    T.check(Multisig.verifyData(m, keys4r, sigsOf(4, (Data*)0, s2, (Data*)0, s4r), 2), "2-of-4 valid");
    T.check(!Multisig.verifyData(m, keys4r, sigsOf(4, (Data*)0, s2, (Data*)0, s4r), 3), "2-of-4 below 3");
    return T.done("multisig");
    }
