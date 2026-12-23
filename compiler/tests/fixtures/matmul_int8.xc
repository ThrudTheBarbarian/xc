//xtc-na: xt6502, m68k — 680 KB of operands and eight million multiply-adds in one case
// matmul_int8.xc — matrix products of bytes summed in i32 (#154): the four
// signedness pairs of A and B, sizes whose rows, columns and k are not
// multiples of the vector width or of the AMX tier's blocks (edges), K = 0,
// extreme values (-128, 127, 0, 255) and a sum that
// wraps. Where the target has int8 kernels (x86-64) each nest calls one;
// everywhere else the loop runs. The check is the same sum by hand in i64,
// truncated to i32, which no kernel takes. (The nests count in u32, as the
// float matmul fixtures do: a nest counting in i32 is not recognised yet.)
#import "Stdio.xc"

void mmSS(i8* a, i8* b, i32* c, u32 M, u32 N, u32 K)
    {
    for (u32 i = (u32)0; i < M; i++)
        for (u32 j = (u32)0; j < N; j++)
            {
            i32 s = 0;
            for (u32 k = (u32)0; k < K; k++)
                s = s + (i32)a[i * K + k] * (i32)b[k * N + j];
            c[i * N + j] = s;
            }
    }

void mmSU(i8* a, u8* b, i32* c, u32 M, u32 N, u32 K)
    {
    for (u32 i = (u32)0; i < M; i++)
        for (u32 j = (u32)0; j < N; j++)
            {
            i32 s = 0;
            for (u32 k = (u32)0; k < K; k++)
                s = s + (i32)a[i * K + k] * (i32)b[k * N + j];
            c[i * N + j] = s;
            }
    }

void mmUS(u8* a, i8* b, i32* c, u32 M, u32 N, u32 K)
    {
    for (u32 i = (u32)0; i < M; i++)
        for (u32 j = (u32)0; j < N; j++)
            {
            i32 s = 0;
            for (u32 k = (u32)0; k < K; k++)
                s = s + (i32)a[i * K + k] * (i32)b[k * N + j];
            c[i * N + j] = s;
            }
    }

void mmUU(u8* a, u8* b, i32* c, u32 M, u32 N, u32 K)
    {
    for (u32 i = (u32)0; i < M; i++)
        for (u32 j = (u32)0; j < N; j++)
            {
            i32 s = 0;
            for (u32 k = (u32)0; k < K; k++)
                s = s + (i32)a[i * K + k] * (i32)b[k * N + j];
            c[i * N + j] = s;
            }
    }

u32 gSeed;
u8 nextByte(void)
    {
    gSeed = gSeed * 1103515245 + 12345;
    u32 r = (gSeed >> 16) & 255;
    // every few: an extreme
    if ((r & 7) == 0) return (u8)0;
    if ((r & 7) == 1) return (u8)255;
    if ((r & 7) == 2) return (u8)128;
    if ((r & 7) == 3) return (u8)127;
    return (u8)r;
    }

// The reference: i64 sums, each operand read through its signedness.
i32 refAt(u8* a, u8* b, bool sa, bool sb, i32 i, i32 j, i32 N, i32 K)
    {
    i64 s = 0;
    for (i32 k = K - 1; k >= 0; k--)
        {
        i64 x = sa ? (i64)(i8)a[i * K + k] : (i64)a[i * K + k];
        i64 y = sb ? (i64)(i8)b[k * N + j] : (i64)b[k * N + j];
        s = s + x * y;
        }
    return (i32)s;
    }

i32 check(u8* what, u8* a, u8* b, i32* c, bool sa, bool sb, i32 M, i32 N, i32 K)
    {
    i32 bad = 0;
    u32 sum = 0;
    for (i32 i = 0; i < M; i++)
        for (i32 j = 0; j < N; j++)
            {
            if (c[i * N + j] != refAt(a, b, sa, sb, i, j, N, K))
                bad = bad + 1;
            sum = sum * 31 + (u32)c[i * N + j];
            }
    Stdio.printf("%s %dx%dx%d: %s %u\n", what, M, N, K, bad == 0 ? "ok" : "WRONG", sum);
    return bad;
    }

i32 run(i32 M, i32 N, i32 K)
    {
    u8* a = new u8[M * K + 1];
    u8* b = new u8[K * N + 1];
    i32* c = new i32[M * N];
    for (i32 i = 0; i < M * K; i++) a[i] = nextByte();
    for (i32 i = 0; i < K * N; i++) b[i] = nextByte();
    i32 bad = 0;
    u32 m = (u32)M;
    u32 n = (u32)N;
    u32 kk = (u32)K;
    mmSS((i8*)a, (i8*)b, c, m, n, kk);
    bad = bad + check("s8 x s8", a, b, c, true, true, M, N, K);
    mmSU((i8*)a, b, c, m, n, kk);
    bad = bad + check("s8 x u8", a, b, c, true, false, M, N, K);
    mmUS(a, (i8*)b, c, m, n, kk);
    bad = bad + check("u8 x s8", a, b, c, false, true, M, N, K);
    mmUU(a, b, c, m, n, kk);
    bad = bad + check("u8 x u8", a, b, c, false, false, M, N, K);
    delete a;
    delete b;
    delete c;
    return bad;
    }

i32 main(void)
    {
    gSeed = 2026;
    i32 bad = run(5, 37, 19);
    bad = bad + run(16, 64, 40);
    // K large enough that u8 x u8 sums pass 2^31 and wrap.
    bad = bad + run(3, 17, 40000);
    // Past 32 rows and columns and 1024 k (the AMX tier's blocks), with
    // edges in each; and K = 0, where C is all zeros.
    bad = bad + run(70, 75, 1100);
    bad = bad + run(4, 20, 0);
    return bad == 0 ? 0 : 1;
    }
