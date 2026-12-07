// ct_x25519.xc — X25519 (RFC 7748) as a Montgomery ladder in :constantTime
// functions (#1040): the ladder swaps with a mask, never a branch on a key
// bit. Field elements are 16 limbs of 16 bits in i64, as in TweetNaCl.
// Checked against RFC 7748 section 5.2's first test vector, and against
// itself: a shared secret computed from both sides agrees.
//xtc-na: xt6502 — about seven minutes in the simulator (it does pass)
#import "Stdio.xc"

// Carry each limb's excess into the next; the top limb's wraps as 38*c,
// since 2^256 = 38 (mod 2^255 - 19).
void car25519(i64* o) :constantTime
{
    for (i32 i = 0; i < 16; i++)
    {
        o[i] = o[i] + ((i64)1 << 16);
        i64 c = o[i] >> 16;
        i32 nx = i < 15 ? i + 1 : 0;
        i64 k = i == 15 ? (i64)38 : (i64)1;
        o[nx] = o[nx] + (c - (i64)1) * k;
        o[i] = o[i] - (c << 16);
    }
}

// Swap p and q when b is 1, keep them when b is 0: a mask, not a branch.
void sel25519(i64* p, i64* q, i64 b) :constantTime
{
    i64 c = ~(b - (i64)1);
    for (i32 i = 0; i < 16; i++)
    {
        i64 t = c & (p[i] ^ q[i]);
        p[i] = p[i] ^ t;
        q[i] = q[i] ^ t;
    }
}

void pack25519(u8* o, i64* n) :constantTime
{
    i64[16] t;
    i64[16] m;
    for (i32 i = 0; i < 16; i++)
        t[i] = n[i];
    car25519(&t[0]);
    car25519(&t[0]);
    car25519(&t[0]);
    for (i32 j = 0; j < 2; j++)
    {
        m[0] = t[0] - (i64)0xffed;
        for (i32 i = 1; i < 15; i++)
        {
            m[i] = t[i] - (i64)0xffff - ((m[i - 1] >> 16) & (i64)1);
            m[i - 1] = m[i - 1] & (i64)0xffff;
        }
        m[15] = t[15] - (i64)0x7fff - ((m[14] >> 16) & (i64)1);
        i64 b = (m[15] >> 16) & (i64)1;
        m[14] = m[14] & (i64)0xffff;
        sel25519(&t[0], &m[0], (i64)1 - b);
    }
    for (i32 i = 0; i < 16; i++)
    {
        o[2 * i] = (u8)(t[i] & (i64)0xff);
        o[2 * i + 1] = (u8)(t[i] >> 8);
    }
}

void unpack25519(i64* o, u8* n) :constantTime
{
    for (i32 i = 0; i < 16; i++)
        o[i] = (i64)n[2 * i] + ((i64)n[2 * i + 1] << 8);
    o[15] = o[15] & (i64)0x7fff;
}

void fadd(i64* o, i64* a, i64* b) :constantTime
{
    for (i32 i = 0; i < 16; i++)
        o[i] = a[i] + b[i];
}

void fsub(i64* o, i64* a, i64* b) :constantTime
{
    for (i32 i = 0; i < 16; i++)
        o[i] = a[i] - b[i];
}

void fmul(i64* o, i64* a, i64* b) :constantTime
{
    i64[31] t;
    for (i32 i = 0; i < 31; i++)
        t[i] = (i64)0;
    for (i32 i = 0; i < 16; i++)
        for (i32 j = 0; j < 16; j++)
            t[i + j] = t[i + j] + a[i] * b[j];
    for (i32 i = 0; i < 15; i++)
        t[i] = t[i] + (i64)38 * t[i + 16];
    for (i32 i = 0; i < 16; i++)
        o[i] = t[i];
    car25519(o);
    car25519(o);
}

// a^(p-2): the exponent is public, so its branch is on a constant.
void inv25519(i64* o, i64* x) :constantTime
{
    i64[16] c;
    for (i32 i = 0; i < 16; i++)
        c[i] = x[i];
    for (i32 a = 253; a >= 0; a--)
    {
        fmul(&c[0], &c[0], &c[0]);
        if (a != 2 && a != 4)
            fmul(&c[0], &c[0], x);
    }
    for (i32 i = 0; i < 16; i++)
        o[i] = c[i];
}

void x25519(u8* q, u8* n, u8* p) :constantTime
{
    u8[32] z;
    i64[16] x;
    i64[16] a;
    i64[16] b;
    i64[16] c;
    i64[16] d;
    i64[16] e;
    i64[16] f;
    i64[16] k;
    for (i32 i = 0; i < 31; i++)
        z[i] = n[i];
    z[31] = (n[31] & (u8)127) | (u8)64;
    z[0] = z[0] & (u8)248;
    unpack25519(&x[0], p);
    for (i32 i = 0; i < 16; i++)
    {
        b[i] = x[i];
        a[i] = (i64)0;
        c[i] = (i64)0;
        d[i] = (i64)0;
        k[i] = (i64)0;
    }
    a[0] = (i64)1;
    d[0] = (i64)1;
    k[0] = (i64)0xDB41;
    k[1] = (i64)1;
    for (i32 i = 254; i >= 0; i--)
    {
        i64 r = (i64)((z[i >> 3] >> (u8)(i & 7)) & (u8)1);
        sel25519(&a[0], &b[0], r);
        sel25519(&c[0], &d[0], r);
        fadd(&e[0], &a[0], &c[0]);
        fsub(&a[0], &a[0], &c[0]);
        fadd(&c[0], &b[0], &d[0]);
        fsub(&b[0], &b[0], &d[0]);
        fmul(&d[0], &e[0], &e[0]);
        fmul(&f[0], &a[0], &a[0]);
        fmul(&a[0], &c[0], &a[0]);
        fmul(&c[0], &b[0], &e[0]);
        fadd(&e[0], &a[0], &c[0]);
        fsub(&a[0], &a[0], &c[0]);
        fmul(&b[0], &a[0], &a[0]);
        fsub(&c[0], &d[0], &f[0]);
        fmul(&a[0], &c[0], &k[0]);
        fadd(&a[0], &a[0], &d[0]);
        fmul(&c[0], &c[0], &a[0]);
        fmul(&a[0], &d[0], &f[0]);
        fmul(&d[0], &b[0], &x[0]);
        fmul(&b[0], &e[0], &e[0]);
        sel25519(&a[0], &b[0], r);
        sel25519(&c[0], &d[0], r);
    }
    inv25519(&c[0], &c[0]);
    fmul(&a[0], &a[0], &c[0]);
    pack25519(q, &a[0]);
}

void hex(u8* s, u8* out)
{
    for (i32 i = 0; i < 32; i++)
    {
        u8 h = s[2 * i];
        u8 l = s[2 * i + 1];
        h = h <= (u8)57 ? h - (u8)48 : h - (u8)87;
        l = l <= (u8)57 ? l - (u8)48 : l - (u8)87;
        out[i] = (u8)((h << 4) | l);
    }
}

// Hex by hand: xt6502's printf reads a width but does not apply it.
void show(string label, u8* v)
{
    Stdio.printf("%s ", label);
    for (i32 i = 0; i < 32; i++)
    {
        u8 h = v[i] >> 4;
        u8 l = v[i] & (u8)15;
        Stdio.printf("%c%c", (i32)(h < (u8)10 ? h + (u8)48 : h + (u8)87), (i32)(l < (u8)10 ? l + (u8)48 : l + (u8)87));
    }
    Stdio.printf("\n");
}

i32 main(void)
{
    u8[32] sk;
    u8[32] u;
    u8[32] out;
    hex((u8*)"a546e36bf0527c9d3b16154b82465edd62144c0ac1fc5a18506a2244ba449ac4", &sk[0]);
    hex((u8*)"e6db6867583030db3594c1a424b15f7c726624ec26b3353b10a903a6d0ab1c4c", &u[0]);
    x25519(&out[0], &sk[0], &u[0]);
    show("rfc7748", &out[0]);

    // Two parties: each public key is the scalar times the base point 9.
    u8[32] base;
    u8[32] a;
    u8[32] b;
    u8[32] pa;
    u8[32] pb;
    u8[32] sa;
    u8[32] sb;
    for (i32 i = 0; i < 32; i++)
    {
        base[i] = (u8)0;
        a[i] = (u8)(i * 7 + 1);
        b[i] = (u8)(255 - i * 5);
    }
    base[0] = (u8)9;
    x25519(&pa[0], &a[0], &base[0]);
    x25519(&pb[0], &b[0], &base[0]);
    x25519(&sa[0], &a[0], &pb[0]);
    x25519(&sb[0], &b[0], &pa[0]);
    bool same = true;
    for (i32 i = 0; i < 32; i++)
        if (sa[i] != sb[i])
            same = false;
    show("shared", &sa[0]);
    Stdio.printf("agree: %s\n", same ? "yes" : "no");
    return 0;
}
