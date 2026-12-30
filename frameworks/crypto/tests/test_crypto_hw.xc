// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// test_crypto_hw.xc — the hardware AES-GCM path against the bitsliced one.
//
// Where xcc reports the AES and carry-less multiply instructions
// (Aes.hardware), the kernels behind __xc_aes_ctr and __xc_ghash are checked
// against Aes.encrypt and Ghash._block on random keys of each size, counters
// whose last word wraps, every block count to 70 and in place; then AES-GCM
// seals every length from 0 to 4097 bytes, with random keys, nonces and aad,
// on both paths, and each box must match byte for byte and open on the other
// path. Without the instructions (or with XC_CRYPTO_SOFT=1) both runs take
// the bitsliced path, and the test says so.
#import "TestUtil.xc"
#import "AesGcm.xc"

u32 gHw = 0;    // Aes.caps() as the program found it

// The path AesGcm takes from here on: the bitsliced one, or what the CPU has.
void useSoftware(bool soft)
    {
    _aesCaps = soft ? 0 : gHw;
    _aesCapsRead = true;
    }

u32 rnd(u32 below)
    {
    u8 b[4];
    SecureRandom.fill(&b[0], 4);
    u32 v = (u32)b[0] | ((u32)b[1] << 8) | ((u32)b[2] << 16) | ((u32)b[3] << 24);
    return v % below;
    }

bool sameBytes(u8* a, u8* b, u32 n)
    {
    for (u32 i = 0; i < n; i++)
        if (a[i] != b[i])
            return false;
    return true;
    }

// __xc_aes_ctr against Aes.encrypt of each counter block, for every block
// count to 70, out of place and in place, with a counter whose last word
// starts a few steps before 2^32.
void kernelCtr(u32 keyLen)
    {
    u8 key[32];
    u8 rk[240];
    SecureRandom.fill(&key[0], keyLen);
    Aes* a = new Aes();
    a.start(&key[0], keyLen);
    u32 rounds = Aes.fipsSchedule(&rk[0], &key[0], keyLen);
    u32 most = 70;
    u8* src = new u8[most * 16];
    u8* hw = new u8[most * 16];
    u8* sw = new u8[most * 16];
    bool ok = true;
    for (u32 n = 0; n <= most && ok; n++)
        {
        u8 cb[16];
        u8 cs[16];
        u8 ks[16];
        SecureRandom.fill(&cb[0], 16);
        SecureRandom.fill(src, n * 16);
        cb[12] = 0xFF;
        cb[13] = 0xFF;
        cb[14] = 0xFF;
        cb[15] = (u8)(0xFF - rnd(6));
        for (u32 i = 0; i < 16; i++)
            cs[i] = cb[i];
        for (u32 b = 0; b < n; b++)
            {
            a.encrypt(&ks[0], &cs[0]);
            for (u32 i = 0; i < 16; i++)
                sw[b * 16 + i] = src[b * 16 + i] ^ ks[i];
            AesGcm._inc32(&cs[0]);
            }
        u8 c0[16];
        for (u32 i = 0; i < 16; i++)
            c0[i] = cb[i];
        __xc_aes_ctr(&rk[0], rounds, &cb[0], src, hw, n);
        ok = sameBytes(hw, sw, n * 16) && sameBytes(&cb[0], &cs[0], 16);
        for (u32 i = 0; i < n * 16; i++)
            hw[i] = src[i];
        __xc_aes_ctr(&rk[0], rounds, &c0[0], hw, hw, n);
        ok = ok && sameBytes(hw, sw, n * 16) && sameBytes(&c0[0], &cs[0], 16);
        if (!ok)
            Stdio.printf("  AES-CTR kernel differs: %u-byte key, %u blocks\n", keyLen, n);
        }
    T.check(ok, String.withFormat("AES-CTR kernel = bitsliced, %u-byte key, 0 to 70 blocks", keyLen));
    delete src;
    delete hw;
    delete sw;
    }

// __xc_ghash against Ghash._block, from Y = 0 and from a random Y, for
// every block count to 40.
void kernelGhash(void)
    {
    u8 h[16];
    u8 data[640];
    bool ok = true;
    for (u32 n = 0; n <= 40 && ok; n++)
        {
        SecureRandom.fill(&h[0], 16);
        SecureRandom.fill(&data[0], 640);
        for (u32 start = 0; start < 2; start++)
            {
            Ghash* g = new Ghash();
            g.start(&h[0]);
            u8 y[16];
            for (u32 i = 0; i < 16; i++)
                y[i] = 0;
            u32 from = 0;
            if (start == 1)
                {
                // A random Y: one block through both first.
                g._block(&data[0]);
                g.finish(&y[0]);
                from = 16;
                }
            for (u32 b = 0; b < n; b++)
                g._block(&data[from + b * 16]);
            u8 want[16];
            g.finish(&want[0]);
            __xc_ghash(&h[0], &y[0], &data[from], n);
            if (!sameBytes(&y[0], &want[0], 16))
                {
                ok = false;
                Stdio.printf("  GHASH kernel differs: %u blocks, start %u\n", n, start);
                }
            }
        }
    T.checkC(ok, "GHASH kernel = bitsliced, 0 to 40 blocks");
    }

// AES-GCM over every length from 0 to 4097: the box sealed on the hardware
// path must equal the bitsliced one, and each must open on the other path.
void gcmAllLengths(void)
    {
    u32 bad = 0;
    u32 most = 4097;
    u8* msg = new u8[most];
    for (u32 n = 0; n <= most; n++)
        {
        u32 kl = 16 + 8 * (n % 3);
        SymmetricKey* key = SymmetricKey.generate(kl);
        // A 12-byte nonce mostly; now and then another length (GHASHed into J0).
        u32 nl = n % 7 == 3 ? 1 + rnd(40) : 12;
        Data* nonce = Data.withLength(nl);
        SecureRandom.fill(nonce.bytes(), nl);
        u32 al = rnd(48);
        Data* aad = al == 0 ? (Data*)0 : Data.withLength(al);
        if (aad != (Data*)0)
            SecureRandom.fill(aad.bytes(), al);
        SecureRandom.fill(msg, n);
        Data* p = Data.withBytes(msg, n);
        useSoftware(false);
        Data* hwBox = AesGcm.sealWithNonce(key, nonce, p, aad);
        useSoftware(true);
        Data* swBox = AesGcm.sealWithNonce(key, nonce, p, aad);
        bool ok = hwBox != (Data*)0 && T.same(hwBox, swBox);
        // Each path opens the other's box.
        Data* o1 = AesGcm.openWithNonce(key, nonce, hwBox, aad);
        useSoftware(false);
        Data* o2 = AesGcm.openWithNonce(key, nonce, swBox, aad);
        ok = ok && declassify(T.same(o1, p) && T.same(o2, p));
        if (!ok)
            {
            if (bad < 10)
                Stdio.printf("  AES-GCM differs: %u bytes, %u-byte key, %u-byte nonce, %u-byte aad\n", n, kl, nl, al);
            bad = bad + 1;
            }
        }
    delete msg;
    useSoftware(false);
    T.check(bad == 0, String.withFormat("AES-GCM hardware = bitsliced, every length 0 to 4097 (%u differ)", bad));
    }

i32 main(void)
    {
    gHw = Aes.caps();
    bool hw = Aes.hardware();
    Stdio.printf("crypto_hw: caps %u; the hardware path %s\n", gHw,
                 hw ? "runs" : "does not run, so both runs are bitsliced");
    if (hw)
        {
        kernelCtr(16);
        kernelCtr(24);
        kernelCtr(32);
        kernelGhash();
        }
    gcmAllLengths();
    return T.done("crypto_hw");
    }
