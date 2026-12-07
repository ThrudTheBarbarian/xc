// ct_mlkem.xc — ML-KEM-512 (FIPS 203) key generation, encapsulation and
// decapsulation, the arithmetic and hashing in :constantTime functions
// (#1040). Decapsulation re-encrypts and compares the ciphertexts by
// OR-ing their differences, then picks the real key or the implicit-
// rejection key with a mask: no branch on secret data. Keccak, the NTT and
// the samplers are written out here; rejection sampling of the public
// matrix branches, but only on public bytes.
//
// It prints H(ek), SHA3-256 of a ciphertext and the shared key for fixed
// seeds; decapsulation of that ciphertext and of a tampered copy. The
// values agree with an independent implementation (OpenSSL's ML-KEM-512)
// given the same seed, ciphertext and tampered ciphertext.
//xtc-na: xt6502 — larger than the xt layout's code regions
#import "Stdio.xc"

u64 KRC[24] = {
    0x0000000000000001, 0x0000000000008082, 0x800000000000808A, 0x8000000080008000,
    0x000000000000808B, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
    0x000000000000008A, 0x0000000000000088, 0x0000000080008009, 0x000000008000000A,
    0x000000008000808B, 0x800000000000008B, 0x8000000000008089, 0x8000000000008003,
    0x8000000000008002, 0x8000000000000080, 0x000000000000800A, 0x800000008000000A,
    0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008 };
i32 KROT[24] = { 1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14, 27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44 };
i32 KPI[24] = { 10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4, 15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1 };

// ── Keccak and the hashes ───────────────────────────────────────────────

u64 rotl64(u64 x, i32 n) :constantTime
{
    return (x << (u64)n) | (x >> (u64)(64 - n));
}

void keccakF(u64* st) :constantTime
{
    u64[5] bc;
    for (i32 r = 0; r < 24; r++)
    {
        for (i32 i = 0; i < 5; i++)
            bc[i] = st[i] ^ st[i + 5] ^ st[i + 10] ^ st[i + 15] ^ st[i + 20];
        for (i32 i = 0; i < 5; i++)
        {
            u64 t = bc[(i + 4) % 5] ^ rotl64(bc[(i + 1) % 5], 1);
            for (i32 j = 0; j < 25; j = j + 5)
                st[j + i] = st[j + i] ^ t;
        }
        u64 t = st[1];
        for (i32 i = 0; i < 24; i++)
        {
            i32 j = KPI[i];
            u64 s = st[j];
            st[j] = rotl64(t, KROT[i]);
            t = s;
        }
        for (i32 j = 0; j < 25; j = j + 5)
        {
            for (i32 i = 0; i < 5; i++)
                bc[i] = st[j + i];
            for (i32 i = 0; i < 5; i++)
                st[j + i] = st[j + i] ^ (~bc[(i + 1) % 5] & bc[(i + 2) % 5]);
        }
        st[0] = st[0] ^ KRC[r];
    }
}

void absorbByte(u64* st, i32 at, u8 b) :constantTime
{
    st[at >> 3] = st[at >> 3] ^ ((u64)b << (u64)(8 * (at & 7)));
}

// The sponge over a whole message: rate in bytes, pad 0x06 for SHA-3 and
// 0x1F for SHAKE.
void keccak(u8* out, i32 outLen, u8* msg, i32 len, i32 rate, u8 pad) :constantTime
{
    u64[25] st;
    for (i32 i = 0; i < 25; i++)
        st[i] = (u64)0;
    i32 off = 0;
    while (len - off >= rate)
    {
        for (i32 i = 0; i < rate; i++)
            absorbByte(&st[0], i, msg[off + i]);
        keccakF(&st[0]);
        off = off + rate;
    }
    for (i32 i = 0; i < len - off; i++)
        absorbByte(&st[0], i, msg[off + i]);
    absorbByte(&st[0], len - off, pad);
    absorbByte(&st[0], rate - 1, (u8)0x80);
    keccakF(&st[0]);
    i32 o = 0;
    while (o < outLen)
    {
        for (i32 i = 0; i < rate && o < outLen; i++)
        {
            out[o] = (u8)(st[i >> 3] >> (u64)(8 * (i & 7)));
            o = o + 1;
        }
        if (o < outLen)
            keccakF(&st[0]);
    }
}

void sha3_256(u8* out, u8* msg, i32 len) :constantTime { keccak(out, 32, msg, len, 136, (u8)0x06); }
void sha3_512(u8* out, u8* msg, i32 len) :constantTime { keccak(out, 64, msg, len, 72, (u8)0x06); }
void shake128(u8* out, i32 outLen, u8* msg, i32 len) :constantTime { keccak(out, outLen, msg, len, 168, (u8)0x1F); }
void shake256(u8* out, i32 outLen, u8* msg, i32 len) :constantTime { keccak(out, outLen, msg, len, 136, (u8)0x1F); }

// ── Arithmetic mod q = 3329 ─────────────────────────────────────────────

i32 ZETA[128];
i32 GAMMA[128];

i32 modq(i32 x) :constantTime
{
    i32 r = x % 3329;
    return r + (3329 & (r >> 31));
}

i32 bitrev7(i32 x)
{
    i32 r = 0;
    for (i32 i = 0; i < 7; i++)
        r = r | (((x >> i) & 1) << (6 - i));
    return r;
}

i32 powq(i32 b, i32 e)
{
    i32 r = 1;
    for (i32 i = 0; i < e; i++)
        r = (r * b) % 3329;
    return r;
}

void initTables()
{
    for (i32 i = 0; i < 128; i++)
    {
        ZETA[i] = powq(17, bitrev7(i));
        GAMMA[i] = powq(17, 2 * bitrev7(i) + 1);
    }
}

void ntt(i32* f) :constantTime
{
    i32 k = 1;
    for (i32 len = 128; len >= 2; len = len / 2)
        for (i32 start = 0; start < 256; start = start + 2 * len)
        {
            i32 z = ZETA[k];
            k = k + 1;
            for (i32 j = start; j < start + len; j++)
            {
                i32 t = modq(z * f[j + len]);
                f[j + len] = modq(f[j] - t);
                f[j] = modq(f[j] + t);
            }
        }
}

void invNtt(i32* f) :constantTime
{
    i32 k = 127;
    for (i32 len = 2; len <= 128; len = len * 2)
        for (i32 start = 0; start < 256; start = start + 2 * len)
        {
            i32 z = ZETA[k];
            k = k - 1;
            for (i32 j = start; j < start + len; j++)
            {
                i32 t = f[j];
                f[j] = modq(t + f[j + len]);
                f[j + len] = modq(z * modq(f[j + len] - t));
            }
        }
    for (i32 j = 0; j < 256; j++)
        f[j] = modq(f[j] * 3303);
}

// h += f * g in the NTT domain.
void mulAcc(i32* h, i32* f, i32* g) :constantTime
{
    for (i32 i = 0; i < 128; i++)
    {
        i32 a0 = f[2 * i];
        i32 a1 = f[2 * i + 1];
        i32 b0 = g[2 * i];
        i32 b1 = g[2 * i + 1];
        i32 c0 = modq(a0 * b0 + modq(a1 * b1) * GAMMA[i]);
        i32 c1 = modq(a0 * b1 + a1 * b0);
        h[2 * i] = modq(h[2 * i] + c0);
        h[2 * i + 1] = modq(h[2 * i + 1] + c1);
    }
}

// ── Sampling and encoding ───────────────────────────────────────────────

// The matrix entry from rho, j and i. Rejection sampling: it branches, but
// on public bytes (rho is part of the public key).
u8 xof[1008];
void sampleNtt(i32* f, u8* rho, i32 j, i32 i)
{
    u8[34] seed;
    for (i32 b = 0; b < 32; b++)
        seed[b] = rho[b];
    seed[32] = (u8)j;
    seed[33] = (u8)i;
    shake128(&xof[0], 1008, &seed[0], 34);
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
    if (n < 256)
        Stdio.printf("sampleNtt: XOF too short\n");
}

u8 prfOut[192];
void cbd(i32* f, u8* s, u8 nonce, i32 eta) :constantTime
{
    u8[33] in2;
    for (i32 b = 0; b < 32; b++)
        in2[b] = s[b];
    in2[32] = nonce;
    shake256(&prfOut[0], 64 * eta, &in2[0], 33);
    for (i32 i = 0; i < 256; i++)
    {
        i32 x = 0;
        i32 y = 0;
        for (i32 j = 0; j < eta; j++)
        {
            i32 bx = 2 * i * eta + j;
            i32 by = 2 * i * eta + eta + j;
            x = x + (((i32)prfOut[bx >> 3] >> (bx & 7)) & 1);
            y = y + (((i32)prfOut[by >> 3] >> (by & 7)) & 1);
        }
        f[i] = modq(x - y);
    }
}

void byteEncode(u8* out, i32* f, i32 d) :constantTime
{
    for (i32 b = 0; b < 32 * d; b++)
        out[b] = (u8)0;
    for (i32 i = 0; i < 256; i++)
    {
        i32 a = f[i];
        for (i32 j = 0; j < d; j++)
        {
            i32 k = i * d + j;
            out[k >> 3] = out[k >> 3] | (u8)((a & 1) << (k & 7));
            a = a >> 1;
        }
    }
}

void byteDecode(i32* f, u8* in2, i32 d) :constantTime
{
    for (i32 i = 0; i < 256; i++)
    {
        i32 a = 0;
        for (i32 j = 0; j < d; j++)
        {
            i32 k = i * d + j;
            a = a | ((((i32)in2[k >> 3] >> (k & 7)) & 1) << j);
        }
        f[i] = d == 12 ? modq(a) : a;
    }
}

// round(2^d * x / q) mod 2^d, and back.
void compress(i32* f, i32 d) :constantTime
{
    for (i32 i = 0; i < 256; i++)
        f[i] = (((f[i] << (d + 1)) + 3329) / 6658) & ((1 << d) - 1);
}

void decompress(i32* f, i32 d) :constantTime
{
    for (i32 i = 0; i < 256; i++)
        f[i] = (3329 * f[i] + (1 << (d - 1))) >> d;
}

// ── K-PKE and ML-KEM-512: k = 2, eta1 = 3, eta2 = 2, du = 10, dv = 4 ────

i32 gA[1024];
i32 gS[512];
i32 gE[512];
i32 gT[512];
i32 gY[512];
i32 gU[512];
i32 gV[256];
i32 gW[256];

void matrix(u8* rho)
{
    for (i32 i = 0; i < 2; i++)
        for (i32 j = 0; j < 2; j++)
            sampleNtt(&gA[(i * 2 + j) * 256], rho, j, i);
}

void pkeKeyGen(u8* ek, u8* dk, u8* d) :constantTime
{
    u8[33] dk2;
    u8[64] rs;
    for (i32 b = 0; b < 32; b++)
        dk2[b] = d[b];
    dk2[32] = (u8)2;
    sha3_512(&rs[0], &dk2[0], 33);
    matrix(&rs[0]);
    for (i32 i = 0; i < 2; i++)
        cbd(&gS[i * 256], &rs[32], (u8)i, 3);
    for (i32 i = 0; i < 2; i++)
        cbd(&gE[i * 256], &rs[32], (u8)(2 + i), 3);
    for (i32 i = 0; i < 2; i++)
    {
        ntt(&gS[i * 256]);
        ntt(&gE[i * 256]);
    }
    for (i32 i = 0; i < 2; i++)
    {
        for (i32 c = 0; c < 256; c++)
            gT[i * 256 + c] = gE[i * 256 + c];
        for (i32 j = 0; j < 2; j++)
            mulAcc(&gT[i * 256], &gA[(i * 2 + j) * 256], &gS[j * 256]);
    }
    for (i32 i = 0; i < 2; i++)
    {
        byteEncode(ek + 384 * i, &gT[i * 256], 12);
        byteEncode(dk + 384 * i, &gS[i * 256], 12);
    }
    for (i32 b = 0; b < 32; b++)
        ek[768 + b] = rs[b];
}

void pkeEncrypt(u8* c, u8* ek, u8* m, u8* r) :constantTime
{
    for (i32 i = 0; i < 2; i++)
        byteDecode(&gT[i * 256], ek + 384 * i, 12);
    matrix(ek + 768);
    for (i32 i = 0; i < 2; i++)
        cbd(&gY[i * 256], r, (u8)i, 3);
    for (i32 i = 0; i < 2; i++)
        cbd(&gE[i * 256], r, (u8)(2 + i), 2);
    cbd(&gW[0], r, (u8)4, 2);
    for (i32 i = 0; i < 2; i++)
        ntt(&gY[i * 256]);
    for (i32 i = 0; i < 2; i++)
    {
        for (i32 x = 0; x < 256; x++)
            gU[i * 256 + x] = 0;
        for (i32 j = 0; j < 2; j++)
            mulAcc(&gU[i * 256], &gA[(j * 2 + i) * 256], &gY[j * 256]);
        invNtt(&gU[i * 256]);
        for (i32 x = 0; x < 256; x++)
            gU[i * 256 + x] = modq(gU[i * 256 + x] + gE[i * 256 + x]);
    }
    for (i32 x = 0; x < 256; x++)
        gV[x] = 0;
    for (i32 j = 0; j < 2; j++)
        mulAcc(&gV[0], &gT[j * 256], &gY[j * 256]);
    invNtt(&gV[0]);
    i32[256] mu;
    byteDecode(&mu[0], m, 1);
    decompress(&mu[0], 1);
    for (i32 x = 0; x < 256; x++)
        gV[x] = modq(gV[x] + gW[x] + mu[x]);
    for (i32 i = 0; i < 2; i++)
    {
        compress(&gU[i * 256], 10);
        byteEncode(c + 320 * i, &gU[i * 256], 10);
    }
    compress(&gV[0], 4);
    byteEncode(c + 640, &gV[0], 4);
}

void pkeDecrypt(u8* m, u8* dk, u8* c) :constantTime
{
    for (i32 i = 0; i < 2; i++)
    {
        byteDecode(&gU[i * 256], c + 320 * i, 10);
        decompress(&gU[i * 256], 10);
        ntt(&gU[i * 256]);
        byteDecode(&gS[i * 256], dk + 384 * i, 12);
    }
    byteDecode(&gV[0], c + 640, 4);
    decompress(&gV[0], 4);
    for (i32 x = 0; x < 256; x++)
        gW[x] = 0;
    for (i32 i = 0; i < 2; i++)
        mulAcc(&gW[0], &gS[i * 256], &gU[i * 256]);
    invNtt(&gW[0]);
    for (i32 x = 0; x < 256; x++)
        gW[x] = modq(gV[x] - gW[x]);
    compress(&gW[0], 1);
    byteEncode(m, &gW[0], 1);
}

// dk = dkPKE (768) || ek (800) || H(ek) (32) || z (32).
void keyGen(u8* ek, u8* dk, u8* d, u8* z) :constantTime
{
    pkeKeyGen(ek, dk, d);
    for (i32 b = 0; b < 800; b++)
        dk[768 + b] = ek[b];
    sha3_256(dk + 1568, ek, 800);
    for (i32 b = 0; b < 32; b++)
        dk[1600 + b] = z[b];
}

void encaps(u8* key, u8* c, u8* ek, u8* m) :constantTime
{
    u8[64] mh;
    u8[64] kr;
    for (i32 b = 0; b < 32; b++)
        mh[b] = m[b];
    sha3_256(&mh[32], ek, 800);
    sha3_512(&kr[0], &mh[0], 64);
    pkeEncrypt(c, ek, m, &kr[32]);
    for (i32 b = 0; b < 32; b++)
        key[b] = kr[b];
}

u8 cAgain[768];
u8 zc[800];
void decaps(u8* key, u8* dk, u8* c) :constantTime
{
    u8[64] mh;
    u8[64] kr;
    u8[32] kBar;
    pkeDecrypt(&mh[0], dk, c);
    for (i32 b = 0; b < 32; b++)
        mh[32 + b] = dk[1568 + b];
    sha3_512(&kr[0], &mh[0], 64);
    for (i32 b = 0; b < 32; b++)
        zc[b] = dk[1600 + b];
    for (i32 b = 0; b < 768; b++)
        zc[32 + b] = c[b];
    shake256(&kBar[0], 32, &zc[0], 800);
    pkeEncrypt(&cAgain[0], dk + 768, &mh[0], &kr[32]);
    // All ones when the ciphertexts differ, without a branch on any byte.
    u32 diff = (u32)0;
    for (i32 b = 0; b < 768; b++)
        diff = diff | (u32)(c[b] ^ cAgain[b]);
    u8 bad = (u8)((u32)0 - ((diff | ((u32)0 - diff)) >> 31));
    for (i32 b = 0; b < 32; b++)
        key[b] = kr[b] ^ (bad & (kr[b] ^ kBar[b]));
}

// ── Driver ──────────────────────────────────────────────────────────────

// Hex by hand: xt6502's printf reads a width but does not apply it.
void show(string label, u8* v, i32 n)
{
    Stdio.printf("%s ", label);
    for (i32 i = 0; i < n; i++)
    {
        u8 h = v[i] >> 4;
        u8 l = v[i] & (u8)15;
        Stdio.printf("%c%c", (i32)(h < (u8)10 ? h + (u8)48 : h + (u8)87), (i32)(l < (u8)10 ? l + (u8)48 : l + (u8)87));
    }
    Stdio.printf("\n");
}

u8 gEk[800];
u8 gDk[1632];
u8 gC[768];

i32 main(void)
{
    initTables();
    u8[32] d;
    u8[32] z;
    u8[32] m;
    for (i32 i = 0; i < 32; i++)
    {
        d[i] = (u8)i;
        z[i] = (u8)(32 + i);
        m[i] = (u8)(255 - i);
    }
    keyGen(&gEk[0], &gDk[0], &d[0], &z[0]);
    show("H(ek)", &gDk[1568], 32);

    u8[32] key;
    encaps(&key[0], &gC[0], &gEk[0], &m[0]);
    u8[32] hc;
    sha3_256(&hc[0], &gC[0], 768);
    show("H(c)", &hc[0], 32);
    show("K", &key[0], 32);

    u8[32] key2;
    decaps(&key2[0], &gDk[0], &gC[0]);
    bool same = true;
    for (i32 i = 0; i < 32; i++)
        if (key2[i] != key[i])
            same = false;
    Stdio.printf("decaps: %s\n", same ? "same key" : "DIFFERENT KEY");

    gC[100] = gC[100] ^ (u8)1;
    u8[32] key3;
    decaps(&key3[0], &gDk[0], &gC[0]);
    show("rejected", &key3[0], 32);
    bool differs = false;
    for (i32 i = 0; i < 32; i++)
        if (key3[i] != key[i])
            differs = true;
    Stdio.printf("implicit rejection: %s\n", differs ? "yes" : "no");
    return 0;
}
