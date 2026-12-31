// SPDX-License-Identifier: MIT
// Copyright (C) 2026 ThrudTheBarbarian@compile-xc.org
// Part of the Crypto framework; see frameworks/crypto/LICENSE.

// MlKem.xc — ML-KEM-768 (FIPS 203): key generation, encapsulation and
// decapsulation, an IND-CCA2 key encapsulation mechanism.
//
//     MlKem768PrivateKey* mine = MlKem768PrivateKey.generate();
//     Data* pub = mine.publicKey().bytes();                 // send these 1184 bytes
//     MlKem768PublicKey* peer = MlKem768PublicKey.withBytes(theirs); // null if not valid
//     MlKem768Encapsulation* e = MlKem768.encapsulate(peer);
//     Data* ct = e.ciphertext();                            // send these 1088 bytes
//     secret: Data* shared = e.sharedSecret();              // 32 bytes, secret
//     secret: Data* same = mine.decapsulate(ct);            // 32 bytes, the same
//
// ML-KEM-768's parameters: k = 3, eta1 = 2, eta2 = 2, du = 10, dv = 4;
// encapsulation key 1184 bytes, decapsulation key 2400 bytes (dkPKE || ek ||
// H(ek) || z), ciphertext 1088 bytes, shared secret 32 bytes. The hashing is
// SHA3-256, SHA3-512, SHAKE128 and SHAKE256 (Sha3.xc).
//
// withBytes() rejects an encapsulation key that fails FIPS 203 §7.2's
// modulus check (any 12-bit coefficient 3329 or more) as well as a wrong
// length; withSecret() rejects a decapsulation key that fails §7.3's check
// (H(ek) must equal the stored hash) as well as a wrong length. Both return
// null rather than raising. generate() returns null if the system's random
// source fails.
//
// Decapsulation re-encrypts the recovered message and compares the
// ciphertexts by OR-ing their differences, then picks the real shared secret
// or the implicit-rejection one J(z || c) with a mask: no branch on secret
// data. Key generation, encapsulation and decapsulation all run :constantTime
// and wipe their secret temporaries; the sampleNTT matrix sampling branches
// only on rho, which is part of the public key (FIPS 203's public input).
#import "Foundation.xc"
#import "Memory.xc"
#import "SecureRandom.xc"
#import "Sha3.xc"
#import "X25519.xc"

// The NTT twiddle factors mod q = 3329: zeta[i] = 17^bitrev7(i), gamma[i] =
// 17^(2*bitrev7(i) + 1).
i32 _mlkemZeta[128] = {
    1, 1729, 2580, 3289, 2642, 630, 1897, 848, 1062, 1919, 193, 797, 2786, 3260, 569, 1746,
    296, 2447, 1339, 1476, 3046, 56, 2240, 1333, 1426, 2094, 535, 2882, 2393, 2879, 1974, 821,
    289, 331, 3253, 1756, 1197, 2304, 2277, 2055, 650, 1977, 2513, 632, 2865, 33, 1320, 1915,
    2319, 1435, 807, 452, 1438, 2868, 1534, 2402, 2647, 2617, 1481, 648, 2474, 3110, 1227, 910,
    17, 2761, 583, 2649, 1637, 723, 2288, 1100, 1409, 2662, 3281, 233, 756, 2156, 3015, 3050,
    1703, 1651, 2789, 1789, 1847, 952, 1461, 2687, 939, 2308, 2437, 2388, 733, 2337, 268, 641,
    1584, 2298, 2037, 3220, 375, 2549, 2090, 1645, 1063, 319, 2773, 757, 2099, 561, 2466, 2594,
    2804, 1092, 403, 1026, 1143, 2150, 2775, 886, 1722, 1212, 1874, 1029, 2110, 2935, 885, 2154 };
i32 _mlkemGamma[128] = {
    17, 3312, 2761, 568, 583, 2746, 2649, 680, 1637, 1692, 723, 2606, 2288, 1041, 1100, 2229,
    1409, 1920, 2662, 667, 3281, 48, 233, 3096, 756, 2573, 2156, 1173, 3015, 314, 3050, 279,
    1703, 1626, 1651, 1678, 2789, 540, 1789, 1540, 1847, 1482, 952, 2377, 1461, 1868, 2687, 642,
    939, 2390, 2308, 1021, 2437, 892, 2388, 941, 733, 2596, 2337, 992, 268, 3061, 641, 2688,
    1584, 1745, 2298, 1031, 2037, 1292, 3220, 109, 375, 2954, 2549, 780, 2090, 1239, 1645, 1684,
    1063, 2266, 319, 3010, 2773, 556, 757, 2572, 2099, 1230, 561, 2768, 2466, 863, 2594, 735,
    2804, 525, 1092, 2237, 403, 2926, 1026, 2303, 1143, 2186, 2150, 1179, 2775, 554, 886, 2443,
    1722, 1607, 1212, 2117, 1874, 1455, 1029, 2300, 2110, 1219, 2935, 394, 885, 2444, 2154, 1175 };

// An encapsulation result: the ciphertext to send and the shared secret.
class MlKem768Encapsulation
    {
    Data* _ciphertext;
    secret: Data* _sharedSecret;

    // The 1088-byte ciphertext.
    Data* ciphertext(void) { return _ciphertext; }

    // The 32-byte shared secret, as a secret Data.
    secret: Data* sharedSecret(void) { return _sharedSecret; }
    }

// An ML-KEM-768 encapsulation (public) key: 1184 bytes.
class MlKem768PublicKey
    {
    u8 _bytes[1184];

    // A key holding d's 1184 bytes, or null when d is null, not 1184 bytes,
    // or fails FIPS 203 §7.2's modulus check.
    static MlKem768PublicKey* withBytes(Data* d)
        {
        if (d == (Data*)0 || d.length() != 1184)
            return (MlKem768PublicKey*)0;
        u8* s = d.bytes();
        if (!MlKem768._ekCheck(s))
            return (MlKem768PublicKey*)0;
        MlKem768PublicKey* k = new MlKem768PublicKey();
        for (u32 i = 0; i < 1184; i++)
            k._bytes[i] = s[i];
        return k;
        }

    // A copy of the key's 1184 bytes.
    Data* bytes(void) { return Data.withBytes(&_bytes[0], 1184); }

    u8* _raw(void) { return &_bytes[0]; }
    }

// An ML-KEM-768 decapsulation (private) key: 2400 bytes, dkPKE || ek ||
// H(ek) || z. The public parts (ek and H(ek)) are also kept alongside, in
// the clear, so decapsulation reads rho and the hash without declassifying
// secret bytes each time.
class MlKem768PrivateKey
    {
    secret: u8 _bytes[2400];
    u8 _ek[1184];
    u8 _h[32];

    // A new random key, or null if the system's random source fails.
    static MlKem768PrivateKey* generate(void)
        {
        secret: Data* d = Data.withLength(32);
        secret: Data* z = Data.withLength(32);
        if (!SecureRandom.fill(d.bytes(), 32))
            return (MlKem768PrivateKey*)0;
        if (!SecureRandom.fill(z.bytes(), 32))
            return (MlKem768PrivateKey*)0;
        return MlKem768PrivateKey.withSeeds(d, z);
        }

    // The key made from FIPS 203's seeds d and z (32 bytes each, secret):
    // the deterministic ML-KEM.KeyGen_internal(d, z). Null when either is not
    // 32 bytes.
    static MlKem768PrivateKey* withSeeds(secret: Data* d, secret: Data* z)
        {
        if (declassify(d == (Data*)0) || declassify(d.length()) != 32)
            return (MlKem768PrivateKey*)0;
        if (declassify(z == (Data*)0) || declassify(z.length()) != 32)
            return (MlKem768PrivateKey*)0;
        MlKem768PrivateKey* k = new MlKem768PrivateKey();
        secret: u8* ds = d.bytes();
        secret: u8* zs = z.bytes();
        MlKem768._keyGen(&k._ek[0], &k._h[0], &k._bytes[0], ds, zs);
        return k;
        }

    // A key holding d's 2400 bytes, or null when d is null, not 2400 bytes,
    // or fails FIPS 203 §7.3's check (H(ek) must be the stored hash).
    static MlKem768PrivateKey* withSecret(secret: Data* d)
        {
        if (declassify(d == (Data*)0) || declassify(d.length()) != 2400)
            return (MlKem768PrivateKey*)0;
        secret: u8* s = d.bytes();
        if (!MlKem768._dkCheck(s))
            return (MlKem768PrivateKey*)0;
        MlKem768PrivateKey* k = new MlKem768PrivateKey();
        for (u32 i = 0; i < 2400; i++)
            k._bytes[i] = s[i];
        for (u32 i = 0; i < 1184; i++)
            k._ek[i] = declassify(s[1152 + i]);
        for (u32 i = 0; i < 32; i++)
            k._h[i] = declassify(s[2336 + i]);
        return k;
        }

    // The matching encapsulation (public) key.
    MlKem768PublicKey* publicKey(void)
        {
        MlKem768PublicKey* p = new MlKem768PublicKey();
        for (u32 i = 0; i < 1184; i++)
            p._bytes[i] = _ek[i];
        return p;
        }

    // A copy of the 1184-byte encapsulation key.
    Data* encapsulationKey(void) { return Data.withBytes(&_ek[0], 1184); }

    // A copy of the 2400-byte decapsulation key, as a secret Data.
    secret: Data* secretBytes(void)
        {
        secret: Data* d = Data.withLength(2400);
        secret: u8* o = d.bytes();
        for (u32 i = 0; i < 2400; i++)
            o[i] = _bytes[i];
        return d;
        }

    // The 32-byte shared secret for an 1088-byte ciphertext, or null when
    // ct is null or not 1088 bytes. A ciphertext that does not re-encrypt
    // gets the implicit-rejection secret, never an error.
    secret: Data* decapsulate(Data* ct)
        {
        if (ct == (Data*)0 || ct.length() != 1088)
            return (Data*)0;
        secret: u8 kS[32];
        MlKem768._decaps(&kS[0], &_bytes[0], &_ek[0], &_h[0], ct.bytes());
        secret: Data* out = Data.withLength(32);
        secret: u8* o = out.bytes();
        for (u32 i = 0; i < 32; i++)
            o[i] = kS[i];
        Memory.wipe((pointer)&kS[0], (u64)32);
        return out;
        }
    }

class MlKem768
    {
    // ── Arithmetic mod q = 3329 ─────────────────────────────────────────

    static secret: i32 _modq(secret: i32 x) : constantTime
        {
        secret: i32 r = x % 3329;
        return r + (3329 & (r >> 31));
        }

    // Forward NTT (FIPS 203 Algorithm 9) on 256 coefficients.
    static void _ntt(secret: i32* f) : constantTime
        {
        i32 k = 1;
        for (i32 len = 128; len >= 2; len = len / 2)
            {
            for (i32 start = 0; start < 256; start = start + 2 * len)
                {
                secret: i32 z = _mlkemZeta[k];
                k = k + 1;
                for (i32 j = start; j < start + len; j++)
                    {
                    secret: i32 t = MlKem768._modq(z * f[j + len]);
                    f[j + len] = MlKem768._modq(f[j] - t);
                    f[j] = MlKem768._modq(f[j] + t);
                    }
                }
            }
        }

    // Inverse NTT (FIPS 203 Algorithm 10), with the 128^-1 = 3303 factor.
    static void _invNtt(secret: i32* f) : constantTime
        {
        i32 k = 127;
        for (i32 len = 2; len <= 128; len = len * 2)
            {
            for (i32 start = 0; start < 256; start = start + 2 * len)
                {
                secret: i32 z = _mlkemZeta[k];
                k = k - 1;
                for (i32 j = start; j < start + len; j++)
                    {
                    secret: i32 t = f[j];
                    f[j] = MlKem768._modq(t + f[j + len]);
                    f[j + len] = MlKem768._modq(z * MlKem768._modq(f[j + len] - t));
                    }
                }
            }
        for (i32 j = 0; j < 256; j++)
            f[j] = MlKem768._modq(f[j] * 3303);
        }

    // h += f * g in the NTT domain (base-case multiplication, Algorithm 11).
    static void _mulAcc(secret: i32* h, secret: i32* f, secret: i32* g) : constantTime
        {
        for (i32 i = 0; i < 128; i++)
            {
            secret: i32 a0 = f[2 * i];
            secret: i32 a1 = f[2 * i + 1];
            secret: i32 b0 = g[2 * i];
            secret: i32 b1 = g[2 * i + 1];
            secret: i32 c0 = MlKem768._modq(a0 * b0 + MlKem768._modq(a1 * b1) * _mlkemGamma[i]);
            secret: i32 c1 = MlKem768._modq(a0 * b1 + a1 * b0);
            h[2 * i] = MlKem768._modq(h[2 * i] + c0);
            h[2 * i + 1] = MlKem768._modq(h[2 * i + 1] + c1);
            }
        }

    // ── Sampling and encoding ────────────────────────────────────────────

    // SampleNTT (Algorithm 7): the matrix entry from public rho, j and i.
    // The rejection loop branches only on rho, which is part of the public
    // key (FIPS 203 notes the sampler's input is public). A fixed 1008-byte
    // SHAKE128 output gives 672 candidates for 256 coefficients; the chance
    // of running short is about 2^-90, and the remaining slots are zeroed.
    static void _sampleNtt(i32* f, u8* rho, i32 j, i32 i)
        {
        u8[34] seed;
        for (i32 b = 0; b < 32; b++)
            seed[b] = rho[b];
        seed[32] = (u8)j;
        seed[33] = (u8)i;
        u8[1008] xof;
        Sha3.shake128(&xof[0], (u32)1008, &seed[0], (u32)34);
        i32 n = 0;
        i32 at = 0;
        while (n < 256 && at + 3 <= 1008)
            {
            i32 d1 = (i32)xof[at] + 256 * ((i32)xof[at + 1] & 15);
            i32 d2 = ((i32)xof[at + 1] >> 4) + 16 * (i32)xof[at + 2];
            at = at + 3;
            if (d1 < 3329)
                {
                f[n] = d1;
                n = n + 1;
                }
            if (d2 < 3329 && n < 256)
                {
                f[n] = d2;
                n = n + 1;
                }
            }
        while (n < 256)
            {
            f[n] = 0;
            n = n + 1;
            }
        }

    // SamplePolyCBD_eta (Algorithm 8) from PRF_eta(s, nonce) = SHAKE256(
    // s || nonce, 64*eta bytes). eta is 2 for ML-KEM-768.
    static void _cbd(secret: i32* f, secret: u8* s, i32 nonce, i32 eta) : constantTime
        {
        secret: u8[33] in2;
        for (i32 b = 0; b < 32; b++)
            in2[b] = s[b];
        in2[32] = (u8)nonce;
        secret: u8[192] out;
        Sha3.shake256(&out[0], (u32)(64 * eta), &in2[0], (u32)33);
        for (i32 i = 0; i < 256; i++)
            {
            secret: i32 x = 0;
            secret: i32 y = 0;
            for (i32 j = 0; j < eta; j++)
                {
                i32 bx = 2 * i * eta + j;
                i32 by = 2 * i * eta + eta + j;
                x = x + (((i32)out[bx >> 3] >> (bx & 7)) & 1);
                y = y + (((i32)out[by >> 3] >> (by & 7)) & 1);
                }
            f[i] = MlKem768._modq(x - y);
            }
        Memory.wipe((pointer)&in2[0], (u64)33);
        Memory.wipe((pointer)&out[0], (u64)192);
        }

    // ByteEncode_d (Algorithm 5): 32*d bytes.
    static void _byteEncode(secret: u8* out, secret: i32* f, i32 d) : constantTime
        {
        for (i32 b = 0; b < 32 * d; b++)
            out[b] = (u8)0;
        for (i32 i = 0; i < 256; i++)
            {
            secret: i32 a = f[i];
            for (i32 j = 0; j < d; j++)
                {
                i32 k = i * d + j;
                secret: u8 bit = (u8)((a & 1) << (k & 7));
                out[k >> 3] = out[k >> 3] | bit;
                a = a >> 1;
                }
            }
        }

    // ByteDecode_d (Algorithm 6): 32*d bytes. For d = 12 the coefficients
    // are reduced mod q first.
    static void _byteDecode(secret: i32* f, secret: u8* in2, i32 d) : constantTime
        {
        for (i32 i = 0; i < 256; i++)
            {
            secret: i32 a = 0;
            for (i32 j = 0; j < d; j++)
                {
                i32 k = i * d + j;
                secret: i32 bit = ((i32)in2[k >> 3] >> (k & 7)) & 1;
                a = a | (bit << j);
                }
            // mod q is the identity for every d below 12 (a < 2^d < q).
            f[i] = MlKem768._modq(a);
            }
        }

    // Compress_d (Algorithm 12): round(2^d * x / q) mod 2^d, in place.
    static void _compress(secret: i32* f, i32 d) : constantTime
        {
        for (i32 i = 0; i < 256; i++)
            f[i] = (((f[i] << (d + 1)) + 3329) / 6658) & ((1 << d) - 1);
        }

    // Decompress_d (Algorithm 13): round(q * x / 2^d), in place.
    static void _decompress(secret: i32* f, i32 d) : constantTime
        {
        for (i32 i = 0; i < 256; i++)
            f[i] = (3329 * f[i] + (1 << (d - 1))) >> d;
        }

    // ── K-PKE and ML-KEM-768: k = 3, eta1 = 2, eta2 = 2, du = 10, dv = 4 ──

    // The 3x3 matrix A_hat from the public seed rho: A[i][j] = SampleNTT(
    // rho || j || i).
    static void _matrix(i32* a, u8* rho)
        {
        for (i32 i = 0; i < 3; i++)
            for (i32 j = 0; j < 3; j++)
                MlKem768._sampleNtt(&a[(i * 3 + j) * 256], rho, j, i);
        }

    // K-PKE.KeyGen (Algorithm 13): ek 1184 secret-scratch bytes, sk 1152
    // secret bytes (dkPKE), from 32-byte seed d.
    static void _pkeKeyGen(secret: u8* ek, secret: u8* sk, secret: u8* d) : constantTime
        {
        secret: u8[33] dk2;
        for (i32 b = 0; b < 32; b++)
            dk2[b] = d[b];
        dk2[32] = (u8)3;
        secret: u8[64] rs;
        Sha3.sha3_512(&rs[0], &dk2[0], (u32)33);
        // rho is published in ek; only it leaves the secret domain here.
        u8[32] rho2;
        for (i32 b = 0; b < 32; b++)
            rho2[b] = declassify(rs[b]);
        i32[2304] a;
        MlKem768._matrix(&a[0], &rho2[0]);
        secret: i32[768] s;
        secret: i32[768] e;
        secret: i32[768] t;
        for (i32 i = 0; i < 3; i++)
            MlKem768._cbd(&s[i * 256], &rs[32], i, 2);
        for (i32 i = 0; i < 3; i++)
            MlKem768._cbd(&e[i * 256], &rs[32], 3 + i, 2);
        for (i32 i = 0; i < 3; i++)
            {
            MlKem768._ntt(&s[i * 256]);
            MlKem768._ntt(&e[i * 256]);
            }
        for (i32 i = 0; i < 3; i++)
            {
            for (i32 c = 0; c < 256; c++)
                t[i * 256 + c] = e[i * 256 + c];
            for (i32 j = 0; j < 3; j++)
                MlKem768._mulAcc(&t[i * 256], &a[(i * 3 + j) * 256], &s[j * 256]);
            }
        for (i32 i = 0; i < 3; i++)
            {
            MlKem768._byteEncode(ek + 384 * i, &t[i * 256], 12);
            MlKem768._byteEncode(sk + 384 * i, &s[i * 256], 12);
            }
        for (i32 b = 0; b < 32; b++)
            ek[1152 + b] = rho2[b];
        Memory.wipe((pointer)&dk2[0], (u64)33);
        Memory.wipe((pointer)&rs[0], (u64)64);
        Memory.wipe((pointer)&s[0], (u64)3072);
        Memory.wipe((pointer)&e[0], (u64)3072);
        Memory.wipe((pointer)&t[0], (u64)3072);
        }

    // K-PKE.Encrypt (Algorithm 14): c 1088 secret-scratch bytes, from the
    // public ek (1184 bytes), message m (32) and coins r (32).
    static void _pkeEncrypt(secret: u8* c, u8* ek, secret: u8* m, secret: u8* r) : constantTime
        {
        secret: i32[768] t;
        for (i32 i = 0; i < 3; i++)
            MlKem768._byteDecode(&t[i * 256], ek + 384 * i, 12);
        i32[2304] a;
        MlKem768._matrix(&a[0], ek + 1152);
        secret: i32[768] y;
        secret: i32[768] e1;
        secret: i32[256] e2;
        for (i32 i = 0; i < 3; i++)
            MlKem768._cbd(&y[i * 256], r, i, 2);
        for (i32 i = 0; i < 3; i++)
            MlKem768._cbd(&e1[i * 256], r, 3 + i, 2);
        MlKem768._cbd(&e2[0], r, 6, 2);
        for (i32 i = 0; i < 3; i++)
            MlKem768._ntt(&y[i * 256]);
        secret: i32[768] u;
        for (i32 i = 0; i < 3; i++)
            {
            for (i32 x = 0; x < 256; x++)
                u[i * 256 + x] = 0;
            for (i32 j = 0; j < 3; j++)
                MlKem768._mulAcc(&u[i * 256], &a[(j * 3 + i) * 256], &y[j * 256]);
            MlKem768._invNtt(&u[i * 256]);
            for (i32 x = 0; x < 256; x++)
                u[i * 256 + x] = MlKem768._modq(u[i * 256 + x] + e1[i * 256 + x]);
            }
        secret: i32[256] v;
        for (i32 x = 0; x < 256; x++)
            v[x] = 0;
        for (i32 j = 0; j < 3; j++)
            MlKem768._mulAcc(&v[0], &t[j * 256], &y[j * 256]);
        MlKem768._invNtt(&v[0]);
        secret: i32[256] mu;
        MlKem768._byteDecode(&mu[0], m, 1);
        MlKem768._decompress(&mu[0], 1);
        for (i32 x = 0; x < 256; x++)
            v[x] = MlKem768._modq(v[x] + e2[x] + mu[x]);
        for (i32 i = 0; i < 3; i++)
            {
            MlKem768._compress(&u[i * 256], 10);
            MlKem768._byteEncode(c + 320 * i, &u[i * 256], 10);
            }
        MlKem768._compress(&v[0], 4);
        MlKem768._byteEncode(c + 960, &v[0], 4);
        Memory.wipe((pointer)&t[0], (u64)3072);
        Memory.wipe((pointer)&y[0], (u64)3072);
        Memory.wipe((pointer)&e1[0], (u64)3072);
        Memory.wipe((pointer)&e2[0], (u64)1024);
        Memory.wipe((pointer)&u[0], (u64)3072);
        Memory.wipe((pointer)&v[0], (u64)1024);
        Memory.wipe((pointer)&mu[0], (u64)1024);
        }

    // K-PKE.Decrypt (Algorithm 15): m 32 secret bytes, from the secret dkPKE
    // sk (1152 bytes) and public ciphertext c (1088 bytes).
    static void _pkeDecrypt(secret: u8* m, secret: u8* sk, u8* c) : constantTime
        {
        secret: i32[768] u;
        secret: i32[768] s;
        secret: i32[256] v;
        for (i32 i = 0; i < 3; i++)
            {
            MlKem768._byteDecode(&u[i * 256], c + 320 * i, 10);
            MlKem768._decompress(&u[i * 256], 10);
            MlKem768._ntt(&u[i * 256]);
            MlKem768._byteDecode(&s[i * 256], sk + 384 * i, 12);
            }
        MlKem768._byteDecode(&v[0], c + 960, 4);
        MlKem768._decompress(&v[0], 4);
        secret: i32[256] w;
        for (i32 x = 0; x < 256; x++)
            w[x] = 0;
        for (i32 i = 0; i < 3; i++)
            MlKem768._mulAcc(&w[0], &s[i * 256], &u[i * 256]);
        MlKem768._invNtt(&w[0]);
        for (i32 x = 0; x < 256; x++)
            w[x] = MlKem768._modq(v[x] - w[x]);
        MlKem768._compress(&w[0], 1);
        MlKem768._byteEncode(m, &w[0], 1);
        Memory.wipe((pointer)&u[0], (u64)3072);
        Memory.wipe((pointer)&s[0], (u64)3072);
        Memory.wipe((pointer)&v[0], (u64)1024);
        Memory.wipe((pointer)&w[0], (u64)1024);
        }

    // ML-KEM.KeyGen_internal(d, z): fills the public ek (1184) and h (32,
    // H(ek)), and the secret decapsulation key dk (2400).
    static void _keyGen(u8* ekOut, u8* hOut, secret: u8* dk, secret: u8* d, secret: u8* z) : constantTime
        {
        secret: u8[1184] ekS;
        MlKem768._pkeKeyGen(&ekS[0], dk, d);
        secret: u8[32] hS;
        Sha3.sha3_256(&hS[0], &ekS[0], (u32)1184);
        for (i32 b = 0; b < 1184; b++)
            ekOut[b] = declassify(ekS[b]);
        for (i32 b = 0; b < 32; b++)
            hOut[b] = declassify(hS[b]);
        for (i32 b = 0; b < 1184; b++)
            dk[1152 + b] = ekS[b];
        for (i32 b = 0; b < 32; b++)
            dk[2336 + b] = hS[b];
        for (i32 b = 0; b < 32; b++)
            dk[2368 + b] = z[b];
        Memory.wipe((pointer)&ekS[0], (u64)1184);
        Memory.wipe((pointer)&hS[0], (u64)32);
        }

    // ML-KEM.Encaps_internal(ek, m): c 1088 secret-scratch bytes, key 32
    // secret bytes, from public ek (1184) and randomness m (32).
    static void _encaps(secret: u8* c, secret: u8* key, u8* ek, secret: u8* m) : constantTime
        {
        secret: u8[64] mh;
        for (i32 b = 0; b < 32; b++)
            mh[b] = m[b];
        Sha3.sha3_256(&mh[32], ek, (u32)1184);
        secret: u8[64] kr;
        Sha3.sha3_512(&kr[0], &mh[0], (u32)64);
        MlKem768._pkeEncrypt(c, ek, m, &kr[32]);
        for (i32 b = 0; b < 32; b++)
            key[b] = kr[b];
        Memory.wipe((pointer)&mh[0], (u64)64);
        Memory.wipe((pointer)&kr[0], (u64)64);
        }

    // ML-KEM.Decaps_internal(dk, c): key 32 secret bytes. dk is the secret
    // 2400-byte key; ek and h are its public parts (the copies kept beside
    // it); c is the public 1088-byte ciphertext.
    static void _decaps(secret: u8* key, secret: u8* dk, u8* ek, u8* h, u8* c) : constantTime
        {
        secret: u8[64] mh;
        MlKem768._pkeDecrypt(&mh[0], dk, c);
        for (i32 b = 0; b < 32; b++)
            mh[32 + b] = h[b];
        secret: u8[64] kr;
        Sha3.sha3_512(&kr[0], &mh[0], (u32)64);
        secret: u8[1120] zc;
        for (i32 b = 0; b < 32; b++)
            zc[b] = dk[2368 + b];
        for (i32 b = 0; b < 1088; b++)
            zc[32 + b] = c[b];
        secret: u8[32] kBar;
        Sha3.shake256(&kBar[0], (u32)32, &zc[0], (u32)1120);
        secret: u8[1088] cAgain;
        MlKem768._pkeEncrypt(&cAgain[0], ek, &mh[0], &kr[32]);
        // All ones when the ciphertexts differ, without a branch on any byte.
        secret: u32 diff = (u32)0;
        for (i32 b = 0; b < 1088; b++)
            diff = diff | (u32)(c[b] ^ cAgain[b]);
        secret: u8 bad = (u8)((u32)0 - ((diff | ((u32)0 - diff)) >> (u32)31));
        for (i32 b = 0; b < 32; b++)
            key[b] = kr[b] ^ (bad & (kr[b] ^ kBar[b]));
        Memory.wipe((pointer)&mh[0], (u64)64);
        Memory.wipe((pointer)&kr[0], (u64)64);
        Memory.wipe((pointer)&zc[0], (u64)1120);
        Memory.wipe((pointer)&kBar[0], (u64)32);
        Memory.wipe((pointer)&cAgain[0], (u64)1088);
        }

    // ── Checks on public keys ────────────────────────────────────────────

    // FIPS 203 §7.2: every 12-bit coefficient of the 768 in ek is below q.
    static bool _ekCheck(u8* p)
        {
        for (u32 i = 0; i < 1152; i = i + 3)
            {
            u32 d1 = (u32)p[i] | (((u32)p[i + 1] & (u32)15) << 8);
            u32 d2 = ((u32)p[i + 1] >> 4) | ((u32)p[i + 2] << 4);
            if (d1 >= 3329 || d2 >= 3329)
                return false;
            }
        return true;
        }

    // FIPS 203 §7.3: H(ek) must equal the hash stored in dk.
    static bool _dkCheck(secret: u8* dk) : constantTime
        {
        u8[1184] ek;
        for (u32 i = 0; i < 1184; i = i + (u32)1)
            ek[i] = declassify(dk[1152 + i]);
        u8[32] h;
        Sha3.sha3_256(&h[0], &ek[0], (u32)1184);
        u8 diff = (u8)0;
        for (u32 i = 0; i < 32; i = i + (u32)1)
            diff = diff | (h[i] ^ declassify(dk[2336 + i]));
        return diff == (u8)0;
        }

    // ── Public interface ─────────────────────────────────────────────────

    // Encapsulate to pub with fresh randomness from the system's random
    // source, or null if pub is null or the random source fails.
    static MlKem768Encapsulation* encapsulate(MlKem768PublicKey* pub)
        {
        if (pub == (MlKem768PublicKey*)0)
            return (MlKem768Encapsulation*)0;
        secret: Data* m = Data.withLength(32);
        secret: u8* mb = m.bytes();
        if (!SecureRandom.fill(mb, 32))
            return (MlKem768Encapsulation*)0;
        return MlKem768.encapsulateWithRandom(pub, m);
        }

    // The same with caller-supplied 32-byte randomness m (secret), for
    // deterministic use; null when pub is null or m is not 32 bytes. In
    // normal use call encapsulate().
    static MlKem768Encapsulation* encapsulateWithRandom(MlKem768PublicKey* pub, secret: Data* m)
        {
        if (pub == (MlKem768PublicKey*)0)
            return (MlKem768Encapsulation*)0;
        if (declassify(m == (Data*)0) || declassify(m.length()) != 32)
            return (MlKem768Encapsulation*)0;
        secret: u8* ms = m.bytes();
        secret: u8[1088] cS;
        secret: u8[32] kS;
        MlKem768._encaps(&cS[0], &kS[0], pub._raw(), ms);
        Data* ct = Data.withLength(1088);
        u8* cb = ct.bytes();
        for (u32 i = 0; i < 1088; i = i + (u32)1)
            cb[i] = declassify(cS[i]);
        Memory.wipe((pointer)&cS[0], (u64)1088);
        secret: Data* ss = Data.withLength(32);
        secret: u8* sb = ss.bytes();
        for (u32 i = 0; i < 32; i = i + (u32)1)
            sb[i] = kS[i];
        Memory.wipe((pointer)&kS[0], (u64)32);
        MlKem768Encapsulation* e = new MlKem768Encapsulation();
        e._ciphertext = ct;
        e._sharedSecret = ss;
        return e;
        }
    }

// ── X-Wing: ML-KEM-768 + X25519 hybrid KEM ───────────────────────────────
//
// draft-connolly-cfrg-xwing-kem-10: the decapsulation key is a 32-byte seed
// expanded with SHAKE256 to 96 bytes (d || z || sk_X), the encapsulation key
// is pk_M (1184) || pk_X (32) = 1216 bytes, the ciphertext is ct_M (1088) ||
// ct_X (32) = 1120 bytes, and the shared secret is SHA3-256(ss_M || ss_X ||
// ct_X || pk_X || XWingLabel), with XWingLabel the six bytes 5c 2e 2f 2f 5e
// 5c.
//
//     XWingPrivateKey* mine = XWingPrivateKey.generate();
//     Data* pub = mine.publicKey().bytes();
//     XWingPublicKey* peer = XWingPublicKey.withBytes(theirs); // null if not valid
//     XWingEncapsulation* e = XWing.encapsulate(peer);
//     Data* ct = e.ciphertext();
//     secret: Data* shared = e.sharedSecret();
//     secret: Data* same = mine.decapsulate(ct);

class XWingEncapsulation
    {
    Data* _ciphertext;
    secret: Data* _sharedSecret;

    // The 1120-byte ciphertext.
    Data* ciphertext(void) { return _ciphertext; }

    // The 32-byte shared secret, as a secret Data.
    secret: Data* sharedSecret(void) { return _sharedSecret; }
    }

// An X-Wing encapsulation (public) key: pk_M (1184) || pk_X (32).
class XWingPublicKey
    {
    u8 _bytes[1216];

    // A key holding d's 1216 bytes, or null when d is null, not 1216 bytes,
    // or its ML-KEM part fails FIPS 203 §7.2's modulus check.
    static XWingPublicKey* withBytes(Data* d)
        {
        if (d == (Data*)0 || d.length() != 1216)
            return (XWingPublicKey*)0;
        u8* s = d.bytes();
        if (!MlKem768._ekCheck(s))
            return (XWingPublicKey*)0;
        XWingPublicKey* k = new XWingPublicKey();
        for (u32 i = 0; i < 1216; i++)
            k._bytes[i] = s[i];
        return k;
        }

    // A copy of the key's 1216 bytes.
    Data* bytes(void) { return Data.withBytes(&_bytes[0], 1216); }

    u8* _raw(void) { return &_bytes[0]; }
    }

// An X-Wing decapsulation (private) key: its 32-byte seed, and the expanded
// ML-KEM key and X25519 scalar it derives.
class XWingPrivateKey
    {
    secret: u8 _seed[32];
    secret: u8 _skX[32];
    u8 _pkX[32];
    MlKem768PrivateKey* _kem;

    // expandDecapsulationKey(seed): SHAKE256 to 96 bytes, then d, z for
    // ML-KEM-768.KeyGen_internal and sk_X for X25519.
    static XWingPrivateKey* _expand(secret: u8* seed)
        {
        XWingPrivateKey* k = new XWingPrivateKey();
        for (u32 i = 0; i < 32; i = i + (u32)1)
            k._seed[i] = seed[i];
        secret: u8 expanded[96];
        Sha3.shake256(&expanded[0], (u32)96, &k._seed[0], (u32)32);
        MlKem768PrivateKey* kem = new MlKem768PrivateKey();
        MlKem768._keyGen(&kem._ek[0], &kem._h[0], &kem._bytes[0], &expanded[0], &expanded[32]);
        k._kem = kem;
        for (u32 i = 0; i < 32; i = i + (u32)1)
            k._skX[i] = expanded[64 + i];
        X25519.base(&k._pkX[0], &k._skX[0]);
        Memory.wipe((pointer)&expanded[0], (u64)96);
        return k;
        }

    // A new random key (32 random seed bytes), or null if the system's
    // random source fails.
    static XWingPrivateKey* generate(void)
        {
        secret: Data* sd = Data.withLength(32);
        secret: u8* sb = sd.bytes();
        if (!SecureRandom.fill(sb, 32))
            return (XWingPrivateKey*)0;
        return XWingPrivateKey._expand(sb);
        }

    // The key for the 32-byte seed d (secret), or null when d is null or not
    // 32 bytes.
    static XWingPrivateKey* withSecret(secret: Data* d)
        {
        if (declassify(d == (Data*)0) || declassify(d.length()) != 32)
            return (XWingPrivateKey*)0;
        secret: u8* s = d.bytes();
        return XWingPrivateKey._expand(s);
        }

    // The matching encapsulation (public) key: pk_M || pk_X.
    XWingPublicKey* publicKey(void)
        {
        XWingPublicKey* p = new XWingPublicKey();
        for (u32 i = 0; i < 1184; i = i + (u32)1)
            p._bytes[i] = _kem._ek[i];
        for (u32 i = 0; i < 32; i = i + (u32)1)
            p._bytes[1184 + i] = _pkX[i];
        return p;
        }

    // A copy of the 1216-byte encapsulation key.
    Data* encapsulationKey(void) { return publicKey().bytes(); }

    // A copy of the 32-byte seed (the decapsulation key), as a secret Data.
    secret: Data* secretBytes(void)
        {
        secret: Data* d = Data.withLength(32);
        secret: u8* o = d.bytes();
        for (u32 i = 0; i < 32; i = i + (u32)1)
            o[i] = _seed[i];
        return d;
        }

    // The 32-byte shared secret for an 1120-byte ciphertext, or null when
    // ct is null or not 1120 bytes.
    secret: Data* decapsulate(Data* ct)
        {
        if (ct == (Data*)0 || ct.length() != 1120)
            return (Data*)0;
        u8* cb = ct.bytes();
        secret: u8 ssM[32];
        MlKem768._decaps(&ssM[0], &_kem._bytes[0], &_kem._ek[0], &_kem._h[0], cb);
        secret: u8 ssX[32];
        X25519.scalarMult(&ssX[0], &_skX[0], cb + 1088);
        secret: Data* out = Data.withLength(32);
        secret: u8* o = out.bytes();
        XWing._combine(o, &ssM[0], &ssX[0], cb + 1088, &_pkX[0]);
        Memory.wipe((pointer)&ssM[0], (u64)32);
        Memory.wipe((pointer)&ssX[0], (u64)32);
        return out;
        }
    }

class XWing
    {
    // SHA3-256(ss_M || ss_X || ct_X || pk_X || 5c2e2f2f5e5c), 32 bytes.
    static void _combine(secret: u8* out, secret: u8* ssM, secret: u8* ssX, u8* ctX, u8* pkX) : constantTime
        {
        secret: u8 buf[134];
        for (i32 i = 0; i < 32; i++)
            {
            buf[i] = ssM[i];
            buf[32 + i] = ssX[i];
            buf[64 + i] = ctX[i];
            buf[96 + i] = pkX[i];
            }
        buf[128] = (u8)0x5c;
        buf[129] = (u8)0x2e;
        buf[130] = (u8)0x2f;
        buf[131] = (u8)0x2f;
        buf[132] = (u8)0x5e;
        buf[133] = (u8)0x5c;
        Sha3.sha3_256(out, &buf[0], (u32)134);
        Memory.wipe((pointer)&buf[0], (u64)134);
        }

    // Encapsulate to pub with fresh randomness, or null if pub is null or
    // the random source fails.
    static XWingEncapsulation* encapsulate(XWingPublicKey* pub)
        {
        if (pub == (XWingPublicKey*)0)
            return (XWingEncapsulation*)0;
        secret: Data* eseed = Data.withLength(64);
        secret: u8* eb = eseed.bytes();
        if (!SecureRandom.fill(eb, 64))
            return (XWingEncapsulation*)0;
        return XWing.encapsulateWithRandom(pub, eseed);
        }

    // The same with caller-supplied 64-byte randomness eseed (secret): the
    // first 32 bytes are the ML-KEM message m, the last 32 the X25519
    // ephemeral scalar. Null when pub is null or eseed is not 64 bytes.
    static XWingEncapsulation* encapsulateWithRandom(XWingPublicKey* pub, secret: Data* eseed)
        {
        if (pub == (XWingPublicKey*)0)
            return (XWingEncapsulation*)0;
        if (declassify(eseed == (Data*)0) || declassify(eseed.length()) != 64)
            return (XWingEncapsulation*)0;
        secret: u8* es = eseed.bytes();
        secret: u8 cM[1088];
        secret: u8 ssM[32];
        MlKem768._encaps(&cM[0], &ssM[0], pub._raw(), es);
        u8 ctX[32];
        X25519.base(&ctX[0], es + 32);
        secret: u8 ssX[32];
        X25519.scalarMult(&ssX[0], es + 32, pub._raw() + 1184);
        Data* ct = Data.withLength(1120);
        u8* cb = ct.bytes();
        for (u32 i = 0; i < 1088; i = i + (u32)1)
            cb[i] = declassify(cM[i]);
        for (u32 i = 0; i < 32; i = i + (u32)1)
            cb[1088 + i] = declassify(ctX[i]);
        secret: Data* ss = Data.withLength(32);
        secret: u8* sb = ss.bytes();
        XWing._combine(sb, &ssM[0], &ssX[0], &ctX[0], pub._raw() + 1184);
        Memory.wipe((pointer)&cM[0], (u64)1088);
        Memory.wipe((pointer)&ssM[0], (u64)32);
        Memory.wipe((pointer)&ssX[0], (u64)32);
        XWingEncapsulation* e = new XWingEncapsulation();
        e._ciphertext = ct;
        e._sharedSecret = ss;
        return e;
        }
    }
