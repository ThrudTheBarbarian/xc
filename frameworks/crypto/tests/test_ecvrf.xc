// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_ecvrf.xc — ECVRF-Ed25519 (RFC 9381) for both registered suites:
// suite 0x03 ECVRF-EDWARDS25519-SHA512-TAI (Appendix B.3, Examples 16-18)
// and suite 0x04 ECVRF-EDWARDS25519-SHA512-ELL2 (Appendix B.4, Examples
// 19-21), plus round trips, determinism, tampered proofs and bad-key and
// bad-input paths.
#import "TestUtil.xc"
#import "EcVrf.xc"

u32 gChecks;

void one(bool tai, string sk, string pk, string alpha, string pi, string beta)
    {
    String* tag = String.withFormat("ECVRF %s %s", tai ? "TAI" : "ELL2", sk);
    EcVrfPrivateKey* k = EcVrfPrivateKey.withSecret(T.hexC(sk));
    T.check(k != (EcVrfPrivateKey*)0, tag);
    if (k == (EcVrfPrivateKey*)0)
        return;
    EcVrfPublicKey* own = k.publicKey();
    T.check(T.same(own.bytes(), T.hexC(pk)), tag);
    Data* al = T.hexC(alpha);
    EcVrfResult* r = tai ? k.proveTai(al) : k.proveEll2(al);
    T.check(r != (EcVrfResult*)0, tag);
    if (r == (EcVrfResult*)0)
        return;
    T.check(T.same(r.proof(), T.hexC(pi)), tag);
    T.check(T.same(r.beta(), T.hexC(beta)), tag);
    EcVrfPublicKey* pub = EcVrfPublicKey.withBytes(T.hexC(pk));
    T.check(pub != (EcVrfPublicKey*)0, tag);
    if (pub == (EcVrfPublicKey*)0)
        return;
    Data* got = tai ? pub.verifyTai(al, T.hexC(pi)) : pub.verifyEll2(al, T.hexC(pi));
    T.check(T.same(got, T.hexC(beta)), tag);
    // The other suite gives different H, so the proof does not verify.
    Data* wrong = tai ? pub.verifyEll2(al, T.hexC(pi)) : pub.verifyTai(al, T.hexC(pi));
    T.check(wrong == (Data*)0, tag);
    }

void behavior(void)
    {
    EcVrfPrivateKey* k = EcVrfPrivateKey.generate();
    T.check(k != (EcVrfPrivateKey*)0, "generate");
    if (k == (EcVrfPrivateKey*)0)
        return;
    Data* alpha = Data.withBytes((u8*)"hello vrf", (u32)9);
    EcVrfPublicKey* pub = k.publicKey();
    T.check(pub.bytes().length() == 32, "pk length");

    // Both suites round-trip, deterministically, on the same key.
    EcVrfResult* r1 = k.proveEll2(alpha);
    EcVrfResult* r2 = k.proveEll2(alpha);
    EcVrfResult* r3 = k.proveTai(alpha);
    T.check(r1 != (EcVrfResult*)0 && r2 != (EcVrfResult*)0 && r3 != (EcVrfResult*)0, "prove");
    if (r1 == (EcVrfResult*)0 || r2 == (EcVrfResult*)0 || r3 == (EcVrfResult*)0)
        return;
    T.check(r1.proof().length() == 80 && r1.beta().length() == 64, "proof and beta lengths");
    T.check(T.same(r1.proof(), r2.proof()) && T.same(r1.beta(), r2.beta()), "ELL2 deterministic");
    T.check(T.same(r3.proof(), k.proveTai(alpha).proof()) && T.same(r3.beta(), k.proveTai(alpha).beta()), "TAI deterministic");
    T.check(!T.same(r1.proof(), r3.proof()), "suites give different proofs");
    T.check(T.same(pub.verifyEll2(alpha, r1.proof()), r1.beta()), "ELL2 verify");
    T.check(T.same(pub.verifyTai(alpha, r3.proof()), r3.beta()), "TAI verify");

    // Another alpha gives another output under the same key.
    Data* other = Data.withBytes((u8*)"hello vrf!", (u32)10);
    EcVrfResult* ro = k.proveEll2(other);
    T.check(ro != (EcVrfResult*)0 && !T.same(ro.beta(), r1.beta()), "different alpha, different beta");
    T.check(pub.verifyEll2(alpha, ro.proof()) == (Data*)0, "proof does not verify for another alpha");
    T.check(pub.verifyEll2(other, r1.proof()) == (Data*)0, "proof does not verify for another alpha (2)");

    // Tampering with any part of the proof fails verification.
    Data* pi = r1.proof();
    for (u32 at = 0; at < 80; at = at + 13)
        {
        Data* bad = Data.withBytes(pi.bytes(), 80);
        bad.setByteAt(at, (u8)(bad.byteAt(at) ^ (u8)1));
        T.check(pub.verifyEll2(alpha, bad) == (Data*)0, String.withFormat("tampered proof byte %u", at));
        }
    T.check(pub.verifyEll2(alpha, Data.withBytes(pi.bytes(), 79)) == (Data*)0, "short proof refused");
    T.check(pub.verifyEll2(alpha, Data.withBytes(pi.bytes(), 81)) == (Data*)0, "long proof refused");
    T.check(pub.verifyEll2((Data*)0, pi) == (Data*)0, "null alpha refused");
    T.check(pub.verifyEll2(alpha, (Data*)0) == (Data*)0, "null proof refused");
    T.check(k.proveEll2((Data*)0) == (EcVrfResult*)0 && k.proveTai((Data*)0) == (EcVrfResult*)0, "null alpha proves to null");

    // Another key does not verify the proof.
    EcVrfPrivateKey* k2 = EcVrfPrivateKey.generate();
    T.check(k2 != (EcVrfPrivateKey*)0 && k2.publicKey().verifyEll2(alpha, pi) == (Data*)0, "wrong key refused");

    // Key encodings: seed round trip, bad lengths and bad points refused.
    Data* seed = k.secretBytes();
    T.check(declassify(seed.length()) == 32 && EcVrfPrivateKey.withSecret(seed) != (EcVrfPrivateKey*)0, "seed encoding");
    T.check(EcVrfPrivateKey.withSecret(Data.withBytes(seed.bytes(), 31)) == (EcVrfPrivateKey*)0, "short seed refused");
    T.check(EcVrfPrivateKey.withSecret((Data*)0) == (EcVrfPrivateKey*)0, "null seed refused");
    T.check(EcVrfPublicKey.withBytes(Data.withBytes(pub.bytes().bytes(), 31)) == (EcVrfPublicKey*)0, "short key refused");
    T.check(EcVrfPublicKey.withBytes((Data*)0) == (EcVrfPublicKey*)0, "null key refused");
    Data* zero = Data.withLength(32);
    T.check(EcVrfPublicKey.withBytes(zero) == (EcVrfPublicKey*)0, "zero key (small order) refused");
    Data* allf = Data.withLength(32);
    for (u32 i = 0; i < 32; i++)
        allf.setByteAt(i, (u8)0xff);
    T.check(EcVrfPublicKey.withBytes(allf) == (EcVrfPublicKey*)0, "non-canonical key refused");
    // y = p (the identity shifted by p): non-canonical.
    Data* yp = Data.withLength(32);
    yp.setByteAt((u32)0, (u8)0xed);
    for (u32 i = 1; i < 31; i++)
        yp.setByteAt(i, (u8)0xff);
    yp.setByteAt((u32)31, (u8)0x7f);
    T.check(EcVrfPublicKey.withBytes(yp) == (EcVrfPublicKey*)0, "y = p key refused");
    }

i32 main(void)
    {
    // RFC 9381 Appendix B.3: ECVRF-EDWARDS25519-SHA512-TAI.
    one(true, "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60", "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a", "", "8657106690b5526245a92b003bb079ccd1a92130477671f6fc01ad16f26f723f26f8a57ccaed74ee1b190bed1f479d9727d2d0f9b005a6e456a35d4fb0daab1268a1b0db10836d9826a528ca76567805", "90cf1df3b703cce59e2a35b925d411164068269d7b2d29f3301c03dd757876ff66b71dda49d2de59d03450451af026798e8f81cd2e333de5cdf4f3e140fdd8ae");
    one(true, "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb", "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c", "72", "f3141cd382dc42909d19ec5110469e4feae18300e94f304590abdced48aed5933bf0864a62558b3ed7f2fea45c92a465301b3bbf5e3e54ddf2d935be3b67926da3ef39226bbc355bdc9850112c8f4b02", "eb4440665d3891d668e7e0fcaf587f1b4bd7fbfe99d0eb2211ccec90496310eb5e33821bc613efb94db5e5b54c70a848a0bef4553a41befc57663b56373a5031");
    one(true, "c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7", "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025", "af82", "9bc0f79119cc5604bf02d23b4caede71393cedfbb191434dd016d30177ccbf8096bb474e53895c362d8628ee9f9ea3c0e52c7a5c691b6c18c9979866568add7a2d41b00b05081ed0f58ee5e31b3a970e", "645427e5d00c62a23fb703732fa5d892940935942101e456ecca7bb217c61c452118fec1219202a0edcf038bb6373241578be7217ba85a2687f7a0310b2df19f");
    // RFC 9381 Appendix B.4: ECVRF-EDWARDS25519-SHA512-ELL2.
    one(false, "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60", "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a", "", "7d9c633ffeee27349264cf5c667579fc583b4bda63ab71d001f89c10003ab46f14adf9a3cd8b8412d9038531e865c341cafa73589b023d14311c331a9ad15ff2fb37831e00f0acaa6d73bc9997b06501", "9d574bf9b8302ec0fc1e21c3ec5368269527b87b462ce36dab2d14ccf80c53cccf6758f058c5b1c856b116388152bbe509ee3b9ecfe63d93c3b4346c1fbc6c54");
    one(false, "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb", "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c", "72", "47b327393ff2dd81336f8a2ef10339112401253b3c714eeda879f12c509072ef055b48372bb82efbdce8e10c8cb9a2f9d60e93908f93df1623ad78a86a028d6bc064dbfc75a6a57379ef855dc6733801", "38561d6b77b71d30eb97a062168ae12b667ce5c28caccdf76bc88e093e4635987cd96814ce55b4689b3dd2947f80e59aac7b7675f8083865b46c89b2ce9cc735");
    one(false, "c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7", "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025", "af82", "926e895d308f5e328e7aa159c06eddbe56d06846abf5d98c2512235eaa57fdce35b46edfc655bc828d44ad09d1150f31374e7ef73027e14760d42e77341fe05467bb286cc2c9d7fde29120a0b2320d04", "121b7f9b9aaaa29099fc04a94ba52784d44eac976dd1a3cca458733be5cd090a7b5fbd148444f17f8daf1fb55cb04b1ae85a626e30a54b4b0f8abf4a43314a58");
    behavior();
    return T.done("ecvrf");
    }
