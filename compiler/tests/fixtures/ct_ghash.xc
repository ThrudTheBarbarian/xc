// ct_ghash.xc — GHASH, the hash of AES-GCM, in :constantTime functions
// (#1040): the GF(2^128) multiply walks every bit of one operand and folds
// with masks, never a table indexed by data or a branch on a bit. Checked
// against the GCM specification's test case 2 (H = AES_K(0) for the zero
// key, one block of ciphertext), and by linearity over four-block messages.
#import "Stdio.xc"

// 0 for a bit of 0, all ones for 1: the mask the multiply selects with.
u64 maskOf(u64 bit) :constantTime
{
    return (u64)0 - (bit & (u64)1);
}

// (zh:zl) = (xh:xl) * (hh:hl) in GCM's bit order: bit 0 is the top of xh.
void gfmul(u64* z, u64 xh, u64 xl, u64 hh, u64 hl) :constantTime
{
    u64 zh = (u64)0;
    u64 zl = (u64)0;
    u64 vh = hh;
    u64 vl = hl;
    for (i32 i = 0; i < 128; i++)
    {
        u64 w = i < 64 ? xh : xl;
        u64 m = maskOf(w >> (u64)(63 - (i & 63)));
        zh = zh ^ (vh & m);
        zl = zl ^ (vl & m);
        u64 r = maskOf(vl);
        vl = (vl >> (u64)1) | (vh << (u64)63);
        vh = (vh >> (u64)1) ^ ((u64)0xE100000000000000 & r);
    }
    z[0] = zh;
    z[1] = zl;
}

u64 load64(u8* p)
{
    u64 v = (u64)0;
    for (i32 i = 0; i < 8; i++)
        v = (v << (u64)8) | (u64)p[i];
    return v;
}

// GHASH over n 16-byte blocks of ciphertext and no additional data, with
// the length block last.
void ghash(u64* y, u8* h, u8* c, i32 n) :constantTime
{
    u64 hh = load64(h);
    u64 hl = load64(h + 8);
    u64[2] t;
    u64 yh = (u64)0;
    u64 yl = (u64)0;
    for (i32 b = 0; b < n; b++)
    {
        gfmul(&t[0], yh ^ load64(c + 16 * b), yl ^ load64(c + 16 * b + 8), hh, hl);
        yh = t[0];
        yl = t[1];
    }
    gfmul(&t[0], yh, yl ^ ((u64)n * (u64)128), hh, hl);
    y[0] = t[0];
    y[1] = t[1];
}

void hex(u8* s, u8* out, i32 n)
{
    for (i32 i = 0; i < n; i++)
    {
        u8 h = s[2 * i];
        u8 l = s[2 * i + 1];
        h = h <= (u8)57 ? h - (u8)48 : h - (u8)87;
        l = l <= (u8)57 ? l - (u8)48 : l - (u8)87;
        out[i] = (u8)((h << 4) | l);
    }
}

// Hex by hand: xt6502's printf reads a width but does not apply it.
void show(string label, u64* y)
{
    Stdio.printf("%s ", label);
    for (i32 w = 0; w < 2; w++)
        for (i32 s = 60; s >= 0; s = s - 4)
        {
            u8 d = (u8)((y[w] >> (u64)s) & (u64)15);
            Stdio.printf("%c", (i32)(d < (u8)10 ? d + (u8)48 : d + (u8)87));
        }
    Stdio.printf("\n");
}

i32 main(void)
{
    u8[16] h;
    u8[16] c;
    u64[2] y;
    hex((u8*)"66e94bd4ef8a2c3b884cfa59ca342b2e", &h[0], 16);
    hex((u8*)"0388dace60b6a392f328c2b971b2fe78", &c[0], 16);
    ghash(&y[0], &h[0], &c[0], 1);
    show("gcm-tc2", &y[0]);

    // Linearity: for messages of one length the data terms of GHASH(a),
    // GHASH(b) and GHASH(a ^ b) cancel, leaving the length block's term,
    // which is GHASH of an all-zero message of that length.
    u8[64] a;
    u8[64] b;
    u8[64] ab;
    u8[64] zero;
    for (i32 i = 0; i < 64; i++)
    {
        a[i] = (u8)(i * 29 + 7);
        b[i] = (u8)(200 - i * 3);
        ab[i] = a[i] ^ b[i];
        zero[i] = (u8)0;
    }
    u64[2] ya;
    u64[2] yb;
    u64[2] yab;
    u64[2] yz;
    ghash(&ya[0], &h[0], &a[0], 4);
    ghash(&yb[0], &h[0], &b[0], 4);
    ghash(&yab[0], &h[0], &ab[0], 4);
    ghash(&yz[0], &h[0], &zero[0], 4);
    show("four-blocks", &ya[0]);
    bool lin = (ya[0] ^ yb[0] ^ yab[0]) == yz[0] && (ya[1] ^ yb[1] ^ yab[1]) == yz[1];
    Stdio.printf("linear: %s\n", lin ? "yes" : "no");
    return 0;
}
