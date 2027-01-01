// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// ct_timing.xc — timing-independence tests in the manner of dudect (Reparaz,
// Balasch, Verbauwhede, "Dude, is my code constant time?", 2017).
//
// For each primitive, inputs of two classes, an all-zero secret and random
// secrets, both drawn the same way (see draw), are run in random order;
// each run is timed. After dropping the slowest tenth of all runs
// (interrupts, migrations), Welch's t-test compares the two classes' times.
// |t| above 10 says the time depends on the secret, and fails; below 4.5 is
// what constant-time code shows. Between the two is reported, not failed:
// noise on a busy machine reaches there.
//
// A control runs first: an early-exit comparison, which is not constant
// time, must show |t| above 10. If the harness cannot see that leak on this
// machine, it could not see the others either, and the run fails.
//
//     ct_timing [runs]        (default 20000 per primitive; X25519, P-256 and ECDSA run a tenth)
#import "Foundation.xc"
#import "Stdio.xc"
#import "MonotonicClock.xc"
#import "Math.xc"
#import "SecureRandom.xc"
#import "ChaCha20.xc"
#import "Poly1305.xc"
#import "EcVrf.xc"
#import "ChaChaPoly.xc"
#import "AesGcm.xc"
#import "X25519.xc"
#import "P256.xc"
#import "MlKem.xc"
#import "Memory.xc"

u32 gFails;

// Sort a[0..n) ascending (shell sort: no recursion, no allocation).
void sortI64(i64* a, u32 n)
    {
    u32 gap = 1;
    while (gap < n / 3)
        gap = gap * 3 + 1;
    while (gap > 0)
        {
        for (u32 i = gap; i < n; i++)
            {
            i64 v = a[i];
            u32 j = i;
            while (j >= gap && a[j - gap] > v)
                {
                a[j] = a[j - gap];
                j = j - gap;
                }
            a[j] = v;
            }
        gap = gap / 3;
        }
    }

// Welch's t over the runs at or below the 90th percentile.
f64 welch(i64* t, u8* cls, u32 n)
    {
    i64* s = new i64[n];
    for (u32 i = 0; i < n; i++)
        s[i] = t[i];
    sortI64(s, n);
    i64 cut = s[(n * 9) / 10];
    delete s;
    f64 m[2];
    f64 q[2];
    f64 c[2];
    for (u32 k = 0; k < 2; k++)
        {
        m[k] = 0.0;
        q[k] = 0.0;
        c[k] = 0.0;
        }
    // Welford's running mean and variance, per class.
    for (u32 i = 0; i < n; i++)
        {
        if (t[i] > cut)
            continue;
        u32 k = (u32)cls[i];
        c[k] = c[k] + 1.0;
        f64 x = (f64)t[i];
        f64 d = x - m[k];
        m[k] = m[k] + d / c[k];
        q[k] = q[k] + d * (x - m[k]);
        }
    if (c[0] < 2.0 || c[1] < 2.0)
        return 0.0;
    f64 v0 = q[0] / (c[0] - 1.0);
    f64 v1 = q[1] / (c[1] - 1.0);
    f64 se = Math.sqrt(v0 / c[0] + v1 / c[1]);
    if (se == 0.0)
        return 0.0;
    return (m[0] - m[1]) / se;
    }

void report(string what, f64 t)
    {
    f64 a = t < 0.0 ? -t : t;
    string verdict = a > 10.0 ? "FAIL" : (a > 4.5 ? "noisy" : "ok");
    Stdio.printf("  %-28s t = %7.2f  %s\n", what, t, verdict);
    if (a > 10.0)
        gFails = gFails + 1;
    }

// The run's class: 0 fixed, 1 random, chosen at random.
void classes(u8* cls, u32 n)
    {
    SecureRandom.fill(cls, n);
    for (u32 i = 0; i < n; i++)
        cls[i] = cls[i] & 1;
    }

// Draw one run's secret: n bytes of zeros (class 0) or of fresh randomness
// (class 1) into dst. Both classes take the same path, randomness drawn
// and then a copy, so the only difference the timer can see is the
// values: a secret written by the random source just before it is read
// loads at another speed than one written by a copy, which alone moves
// |t| past 10 on some machines.
// drawFrom does the same with a fixed secret in place of the zeros, for a
// primitive to which zero is not a valid secret.
u8 gZero[64];
u8 gFresh[64];
void drawFrom(u8* dst, u32 n, u8 c, u8* fixed)
    {
    SecureRandom.fill(&gFresh[0], n);
    u8* from = c == 0 ? fixed : &gFresh[0];
    for (u32 k = 0; k < n; k++)
        dst[k] = from[k];
    }

void draw(u8* dst, u32 n, u8 c) { drawFrom(dst, n, c, &gZero[0]); }

void chachaBlock(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 key[32];
    u8 nonce[12];
    u8 out[64];
    Memory.wipe((pointer)&nonce[0], 12);
    for (u32 i = 0; i < n; i++)
        {
        draw(&key[0], 32, cls[i]);
        i64 a = MonotonicClock.monotonicNanos();
        for (u32 r = 0; r < 16; r++)
            ChaCha20.block(&out[0], &key[0], r, &nonce[0]);
        t[i] = MonotonicClock.monotonicNanos() - a;
        }
    report("ChaCha20 block (key)", welch(t, cls, n));
    delete t;
    delete cls;
    }

void poly1305(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 key[32];
    u8 msg[64];
    u8 tag[16];
    SecureRandom.fill(&msg[0], 64);
    for (u32 i = 0; i < n; i++)
        {
        draw(&key[0], 32, cls[i]);
        i64 a = MonotonicClock.monotonicNanos();
        for (u32 r = 0; r < 8; r++)
            Poly1305.mac(&tag[0], &key[0], &msg[0], 64);
        t[i] = MonotonicClock.monotonicNanos() - a;
        }
    report("Poly1305 (key)", welch(t, cls, n));
    delete t;
    delete cls;
    }

// A forged tag wrong in its first byte against one wrong in its last: an
// early-exit comparison would answer the first sooner.
void tagCheck(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    SymmetricKey* k = SymmetricKey.generate(32);
    Data* msg = Data.withLength(64);
    Data* nonce = Data.withLength(12);
    Data* box = ChaChaPoly.sealWithNonce(k, nonce, msg, (Data*)0);
    u32 last = box.length() - 1;
    u32 first = box.length() - 16;
    for (u32 i = 0; i < n; i++)
        {
        Data* bad = Data.withData(box);
        u32 at = cls[i] == 0 ? first : last;
        bad.setByteAt(at, bad.byteAt(at) ^ 1);
        i64 a = MonotonicClock.monotonicNanos();
        for (u32 r = 0; r < 4; r++)
            ChaChaPoly.openWithNonce(k, nonce, bad, (Data*)0);
        t[i] = MonotonicClock.monotonicNanos() - a;
        }
    report("ChaChaPoly tag check", welch(t, cls, n));
    delete t;
    delete cls;
    }

// AES under an all-zero key against random keys (key schedule and rounds),
// and under one key on an all-zero block against random blocks.
void aes(u32 n, bool keyed)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 key[32];
    u8 blk[16];
    u8 out[16];
    SecureRandom.fill(&key[0], 32);
    SecureRandom.fill(&blk[0], 16);
    Aes* a = new Aes();
    a.start(&key[0], 32);
    for (u32 i = 0; i < n; i++)
        {
        u8* v = keyed ? &key[0] : &blk[0];
        u32 vn = keyed ? 32 : 16;
        draw(v, vn, cls[i]);
        i64 s0 = MonotonicClock.monotonicNanos();
        if (keyed)
            a.start(&key[0], 32);
        for (u32 r = 0; r < 4; r++)
            a.encrypt(&out[0], &blk[0]);
        t[i] = MonotonicClock.monotonicNanos() - s0;
        }
    report(keyed ? "AES-256 (key)" : "AES-256 (block)", welch(t, cls, n));
    delete t;
    delete cls;
    }

// GHASH over all-zero blocks against random blocks, under a random key.
void ghash(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 h[16];
    u8 blk[64];
    u8 out[16];
    SecureRandom.fill(&h[0], 16);
    Ghash* g = new Ghash();
    for (u32 i = 0; i < n; i++)
        {
        draw(&blk[0], 64, cls[i]);
        i64 s0 = MonotonicClock.monotonicNanos();
        g.start(&h[0]);
        for (u32 r = 0; r < 4; r++)
            g.update(&blk[0], 64);
        g.finish(&out[0]);
        t[i] = MonotonicClock.monotonicNanos() - s0;
        }
    report("GHASH (data)", welch(t, cls, n));
    delete t;
    delete cls;
    }

// AES-256-GCM sealing 256 bytes on the path AesGcm takes here (the CPU's
// AES and carry-less multiply where Aes.hardware() says so): under an
// all-zero key against random keys, and one key on all-zero plaintext
// against random plaintext.
void aesGcm(u32 n, bool keyed)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 key[32];
    u8 nonce[12];
    u8 msg[256];
    u8 out[256];
    u8 tag[16];
    SecureRandom.fill(&key[0], 32);
    SecureRandom.fill(&nonce[0], 12);
    SecureRandom.fill(&msg[0], 256);
    for (u32 i = 0; i < n; i++)
        {
        if (keyed)
            draw(&key[0], 32, cls[i]);
        else
            {
            draw(&msg[0], 64, cls[i]);
            draw(&msg[64], 64, cls[i]);
            draw(&msg[128], 64, cls[i]);
            draw(&msg[192], 64, cls[i]);
            }
        i64 s0 = MonotonicClock.monotonicNanos();
        for (u32 r = 0; r < 2; r++)
            AesGcm._seal(&key[0], 32, &nonce[0], 12, &msg[0], 256, (u8*)0, 0, &out[0], &tag[0]);
        t[i] = MonotonicClock.monotonicNanos() - s0;
        }
    bool hw = Aes.hardware();
    report(keyed ? (hw ? "AES-256-GCM hw (key)" : "AES-256-GCM (key)")
                 : (hw ? "AES-256-GCM hw (data)" : "AES-256-GCM (data)"), welch(t, cls, n));
    delete t;
    delete cls;
    }

// The control: compare 64 bytes, stopping at the first difference, against
// a buffer that differs in its first byte (class 0) or not at all (class 1).
bool leakyEqual(u8* a, u8* b, u32 n)
    {
    for (u32 i = 0; i < n; i++)
        if (a[i] != b[i])
            return false;
    return true;
    }

f64 control(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 a[64];
    u8 b[64];
    SecureRandom.fill(&a[0], 64);
    u32 hits = 0;
    for (u32 i = 0; i < n; i++)
        {
        for (u32 k = 0; k < 64; k++)
            b[k] = a[k];
        if (cls[i] == 0)
            b[0] = b[0] ^ 1;
        i64 s0 = MonotonicClock.monotonicNanos();
        for (u32 r = 0; r < 64; r++)
            if (leakyEqual(&a[0], &b[0], 64))
                hits = hits + 1;
        t[i] = MonotonicClock.monotonicNanos() - s0;
        }
    f64 tv = welch(t, cls, n);
    delete t;
    delete cls;
    Stdio.printf("  %-28s t = %7.2f  (must exceed 10; %u)\n", "control: early-exit compare", tv, hits & 1);
    return tv < 0.0 ? -tv : tv;
    }

void x25519(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 scalar[32];
    u8 point[32];
    u8 out[32];
    SecureRandom.fill(&point[0], 32);
    for (u32 i = 0; i < n; i++)
        {
        draw(&scalar[0], 32, cls[i]);
        i64 a = MonotonicClock.monotonicNanos();
        X25519.scalarMult(&out[0], &scalar[0], &point[0]);
        t[i] = MonotonicClock.monotonicNanos() - a;
        }
    report("X25519 (scalar)", welch(t, cls, n));
    delete t;
    delete cls;
    }

// P-256 variable-base multiplication by the scalar 1, the fixed class
// (the point stays at infinity until the last step), against random
// scalars. A random scalar of n or more, about one in 2^32, still takes
// the same path.
void p256(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 fixed[32];
    u8 scalar[32];
    u8 point[65];
    u8 out[65];
    for (u32 k = 0; k < 32; k++)
        fixed[k] = 0;
    fixed[31] = 1;
    SecureRandom.fill(&scalar[0], 32);
    scalar[0] = scalar[0] & 0x7F;
    P256.mulGen(&point[0], &scalar[0]);
    for (u32 i = 0; i < n; i++)
        {
        drawFrom(&scalar[0], 32, cls[i], &fixed[0]);
        i64 a = MonotonicClock.monotonicNanos();
        P256.mul(&out[0], &point[0], &scalar[0]);
        t[i] = MonotonicClock.monotonicNanos() - a;
        }
    report("P-256 (scalar)", welch(t, cls, n));
    delete t;
    delete cls;
    }

// ECVRF proving with Elligator 2 under a fixed valid seed, the fixed
// class, against random seeds: the hash-to-curve salt is the public key
// (which follows from the seed), and the nonce, the point multiplications
// and the proof scalar all follow from the secret.
void ecvrfEll2(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 fixed[32];
    u8 seed[32];
    SecureRandom.fill(&fixed[0], 32);
    Data* alpha = Data.withLength(16);
    SecureRandom.fill(alpha.bytes(), 16);
    for (u32 i = 0; i < n; i++)
        {
        drawFrom(&seed[0], 32, cls[i], &fixed[0]);
        i64 a = MonotonicClock.monotonicNanos();
        EcVrfPrivateKey* k = EcVrfPrivateKey.withSecret(Data.withBytes(&seed[0], 32));
        EcVrfResult* r = k.proveEll2(alpha);
        t[i] = MonotonicClock.monotonicNanos() - a;
        }
    report("ECVRF ELL2 prove (seed)", welch(t, cls, n));
    delete t;
    delete cls;
    }

// ECVRF proving with try-and-increment: its hash-to-curve loop repeats a
// data-dependent number of times, but only on public data (the public key
// and alpha), so the public key and alpha are held fixed here and only the
// secret scalar and nonce prefix vary, as for ELL2: the fixed class is one
// fixed scalar and prefix (clamped as a key's are), the other random ones.
void ecvrfTai(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 sec[64];
    u8 fixed[64];
    SecureRandom.fill(&fixed[0], 64);
    fixed[0] = fixed[0] & 248;
    fixed[31] = (fixed[31] & 127) | 64;
    // A valid public key (the RFC 9381 B.3 Example 16 key) and alpha.
    u8 pk[32] = { 0xd7, 0x5a, 0x98, 0x01, 0x82, 0xb1, 0x0a, 0xb7, 0xd5, 0x4b, 0xfe, 0xd3, 0xc9, 0x64, 0x07, 0x3a, 0x0e, 0xe1, 0x72, 0xf3, 0xda, 0xa6, 0x23, 0x25, 0xaf, 0x02, 0x1a, 0x68, 0xf7, 0x07, 0x51, 0x1a };
    Data* alpha = Data.withLength(16);
    SecureRandom.fill(alpha.bytes(), 16);
    for (u32 i = 0; i < n; i++)
        {
        drawFrom(&sec[0], 64, cls[i], &fixed[0]);
        sec[0] = sec[0] & 248;
        sec[31] = (sec[31] & 127) | 64;
        i64 a = MonotonicClock.monotonicNanos();
        EcVrfResult* r = EcVrf._prove((u8)3, &sec[0], &sec[32], &pk[0], alpha);
        t[i] = MonotonicClock.monotonicNanos() - a;
        }
    report("ECVRF TAI prove (secret)", welch(t, cls, n));
    delete t;
    delete cls;
    }

// ECDSA signing of one digest under a fixed valid key, the fixed class,
// against random keys: the RFC 6979 nonce, kG, 1/k and s all follow from
// the key. A random key of n or more, about one in 2^32, is refused at once.
void ecdsa(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 fixed[32];
    u8 key[32];
    u8 digest[32];
    u8 sig[64];
    SecureRandom.fill(&fixed[0], 32);
    fixed[0] = fixed[0] & 0x7F;
    fixed[31] = fixed[31] | 1;
    SecureRandom.fill(&digest[0], 32);
    for (u32 i = 0; i < n; i++)
        {
        drawFrom(&key[0], 32, cls[i], &fixed[0]);
        i64 a = MonotonicClock.monotonicNanos();
        P256.sign(&sig[0], &key[0], &digest[0]);
        t[i] = MonotonicClock.monotonicNanos() - a;
        }
    report("ECDSA sign (key)", welch(t, cls, n));
    delete t;
    delete cls;
    }

// ML-KEM-768 encapsulation under one fixed public key: the fixed class is
// an all-zero message m, the other random m (both drawn the same way). The
// key generation is not timed here: its matrix sampling reads rho, which is
// part of the public key and may branch on it.
void mlkemEncaps(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 d[32];
    u8 z[32];
    Memory.wipe((pointer)&d[0], 32);
    Memory.wipe((pointer)&z[0], 32);
    u8 ek[1184];
    u8 h[32];
    u8 dk[2400];
    MlKem768._keyGen(&ek[0], &h[0], &dk[0], &d[0], &z[0]);
    u8 m[32];
    u8 c[1088];
    u8 key[32];
    for (u32 i = 0; i < n; i++)
        {
        draw(&m[0], 32, cls[i]);
        i64 a = MonotonicClock.monotonicNanos();
        for (u32 r = 0; r < 4; r++)
            MlKem768._encaps(&c[0], &key[0], &ek[0], &m[0]);
        t[i] = MonotonicClock.monotonicNanos() - a;
        }
    report("ML-KEM-768 encaps (m)", welch(t, cls, n));
    delete t;
    delete cls;
    }

// ML-KEM-768 decapsulation under one fixed key: the fixed class is a
// ciphertext that decapsulates normally, the other the same ciphertext with
// one bit changed, which takes the implicit-rejection selection. Both are
// copied into the working buffer the same way.
void mlkemDecaps(u32 n)
    {
    i64* t = new i64[n];
    u8* cls = new u8[n];
    classes(cls, n);
    u8 d[32];
    u8 z[32];
    Memory.wipe((pointer)&d[0], 32);
    Memory.wipe((pointer)&z[0], 32);
    u8 ek[1184];
    u8 h[32];
    u8 dk[2400];
    MlKem768._keyGen(&ek[0], &h[0], &dk[0], &d[0], &z[0]);
    u8 m[32];
    Memory.wipe((pointer)&m[0], 32);
    u8 good[1088];
    u8 key[32];
    MlKem768._encaps(&good[0], &key[0], &ek[0], &m[0]);
    u8 bad[1088];
    for (u32 k = 0; k < 1088; k++)
        bad[k] = good[k];
    bad[100] = bad[100] ^ (u8)1;
    u8 ct[1088];
    u8 out[32];
    for (u32 i = 0; i < n; i++)
        {
        u8* from = cls[i] == 0 ? &good[0] : &bad[0];
        for (u32 k = 0; k < 1088; k++)
            ct[k] = from[k];
        i64 a = MonotonicClock.monotonicNanos();
        for (u32 r = 0; r < 4; r++)
            MlKem768._decaps(&out[0], &dk[0], &ek[0], &h[0], &ct[0]);
        t[i] = MonotonicClock.monotonicNanos() - a;
        }
    report("ML-KEM-768 decaps (ct)", welch(t, cls, n));
    delete t;
    delete cls;
    }

i32 main(i32 argc, u8** argv)
    {
    u32 n = 20000;
    if (argc > 1)
        {
        n = 0;
        for (u8* p = argv[1]; *p >= '0' && *p <= '9'; p++)
            n = n * 10 + (u32)(*p - '0');
        }
    gFails = 0;
    Stdio.printf("ct_timing: %u runs per primitive\n", n);
    if (control(n) <= 10.0)
        {
        Stdio.printf("FAIL ct_timing: the control's leak was not seen, so the timings below would mean nothing\n");
        return 1;
        }
    chachaBlock(n);
    poly1305(n);
    tagCheck(n);
    aes(n, true);
    aes(n, false);
    ghash(n);
    aesGcm(n, true);
    aesGcm(n, false);
    x25519(n / 10);
    p256(n / 10);
    ecvrfEll2(n / 10);
    ecvrfTai(n / 10);
    ecdsa(n / 10);
    mlkemEncaps(n / 10);
    mlkemDecaps(n / 10);
    if (gFails > 0)
        {
        Stdio.printf("FAIL ct_timing (%u)\n", gFails);
        return 1;
        }
    Stdio.printf("PASS ct_timing\n");
    return 0;
    }
