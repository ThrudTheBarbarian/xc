// par_matmul_gpu — par blocks that compute one element of a matrix product
// per work item, which the GPU runtimes run as tiles (ParGemmGpu.xc). Each
// result is checked element by element, bit for bit, against the same sum
// on the CPU in k order from +0.0: a separate multiply and add under
// :goal(accuracy). Under :goal(speed), with XC_MM_STRICT set
// (tests/par/matmul-gpu.sh, where every block runs on the GPU) the speed
// blocks must give the fused chain; elsewhere any fusion is allowed, so a
// speed result need only be within the sum's rounding error. Sizes cover one
// element, the tile edges (63, 64, 65, 127, 129, 257), no k at all,
// non-square shapes, offsets, row strides wider than the matrix, a column
// stride, a transposed B, and f64. Every write is provably disjoint; the one
// warning is the f64 block's on Apple GPUs, which have no double.
//
//xtc-na: xt6502, m68k, arm9, wasm32 — no page-aligned helper there
//xtc-warn: this 'par' block runs on the CPU only, because it uses double, which Apple GPUs do not have
#import "Stdio.xc"
#import "Par.xc"
#import "Platform.xc"

float fmaf(float a, float b, float c);

bool gStrict;

float rnd(u32* st)
    {
    st[0] = st[0] * (u32)1664525 + (u32)1013904223;
    return (float)(st[0] >> 8) / 16777216.0 - 0.5;
    }

void mmAcc(simd: float* a, simd: float* b, simd: float* c, u32 m, u32 n, u32 kk)
    {
    par mm_acc :grid(n, m) :goal(accuracy)
        {
        float s = 0.0;
        for (u32 k = (u32)0; k < kk; k++)
            s = s + a[par.y * kk + k] * b[k * n + par.x];
        c[par.y * n + par.x] = s;
        }
    }

void mmFast(simd: float* a, simd: float* b, simd: float* c, u32 m, u32 n, u32 kk)
    {
    par mm_fast :grid(n, m) :goal(speed)
        {
        float s = 0.0;
        for (u32 k = (u32)0; k < kk; k++)
            s = s + a[par.y * kk + k] * b[k * n + par.x];
        c[par.y * n + par.x] = s;
        }
    }

// A view: A from row 3, column 2 of a wider matrix; B transposed (its rows are
// C's columns); C at an offset, every other column of a matrix twice as wide.
// The grid is a constant 129 x 65, so C's strides are constants the compiler can check:
// 258 * y + 2 * x is twice the work item's index, and no two items write one
// element.
void mmView(simd: float* a, simd: float* b, simd: float* c, u32 m, u32 kk, u32 lda, u32 ldb)
    {
    u32 oa = (u32)3 * lda + (u32)2;
    par mm_view :grid(129, 65) :goal(accuracy)
        {
        float s = 0.0;
        for (u32 k = (u32)0; k < kk; k++)
            s = s + a[oa + par.y * lda + k] * b[par.x * ldb + k];
        c[(u32)5 + par.y * (u32)258 + par.x * (u32)2] = s;
        }
    }

void mmF64(simd: double* a, simd: double* b, simd: double* c, u32 m, u32 n, u32 kk)
    {
    par mm_f64 :grid(n, m) :goal(accuracy)
        {
        double s = 0.0d;
        for (u32 k = (u32)0; k < kk; k++)
            s = s + a[par.y * kk + k] * b[k * n + par.x];
        c[par.y * n + par.x] = s;
        }
    }

// The CPU's sum for C[i][j] of an A with row stride lda (from ao) and a B
// read at bo + k * bk + j * bj; `fused` with fmaf.
float ref(float* a, u32 ao, u32 lda, float* b, u32 bo, u32 bk, u32 bj, u32 i, u32 j, u32 kk, bool fused)
    {
    float s = 0.0;
    for (u32 k = (u32)0; k < kk; k++) :goal(accuracy)
        {
        float x = a[ao + i * lda + k];
        float y = b[bo + k * bk + j * bj];
        if (fused)
            s = fmaf(x, y, s);
        else
            {
            float p = x * y;
            s = s + p;
            }
        }
    return s;
    }

// The size of C[i][j]'s rounding error under :goal(speed): the sum of
// |a·b| over k, times k units in the last place. Any grouping of fused and
// separate steps lands within it.
float slack(float* a, u32 lda, float* b, u32 n, u32 i, u32 j, u32 kk)
    {
    float t = 0.0;
    for (u32 k = (u32)0; k < kk; k++) :goal(accuracy)
        {
        float p = a[i * lda + k] * b[k * n + j];
        t = t + (p < 0.0 ? -p : p);
        }
    return t * (float)(kk + (u32)1) * 0.00000012;
    }

bool same(float x, float y)
    {
    return *(u32*)&x == *(u32*)&y;
    }

void runF32(u32 m, u32 n, u32 kk)
    {
    simd: float* a = new float[m * kk + (u32)16];
    simd: float* b = new float[kk * n + (u32)16];
    simd: float* c = new float[m * n + (u32)16];
    u32 st = m * (u32)7919 + n * (u32)31 + kk;
    for (u32 i = (u32)0; i < m * kk; i++) a[i] = rnd(&st);
    for (u32 i = (u32)0; i < kk * n; i++) b[i] = rnd(&st);
    for (u32 i = (u32)0; i < m * n; i++) c[i] = 7.0;
    mmAcc(a, b, c, m, n, kk);
    u32 bad = (u32)0;
    for (u32 i = (u32)0; i < m; i++) : serial
        for (u32 j = (u32)0; j < n; j++)
            if (!same(c[i * n + j], ref(a, (u32)0, kk, b, (u32)0, n, (u32)1, i, j, kk, false)))
                bad = bad + (u32)1;
    Stdio.printf("accuracy %ux%ux%u: %u differ\n", m, n, kk, bad);
    for (u32 i = (u32)0; i < m * n; i++) c[i] = 7.0;
    mmFast(a, b, c, m, n, kk);
    bad = (u32)0;
    for (u32 i = (u32)0; i < m; i++) : serial
        for (u32 j = (u32)0; j < n; j++)
            {
            float got = c[i * n + j];
            bool ok = same(got, ref(a, (u32)0, kk, b, (u32)0, n, (u32)1, i, j, kk, true));
            if (!ok && !gStrict)
                {
                // Off the GPU any fusion is allowed under speed: within the
                // rounding error of the fused chain.
                float d = got - ref(a, (u32)0, kk, b, (u32)0, n, (u32)1, i, j, kk, true);
                ok = (d < 0.0 ? -d : d) <= slack(a, kk, b, n, i, j, kk);
                }
            if (!ok)
                bad = bad + (u32)1;
            }
    Stdio.printf("speed    %ux%ux%u: %u differ\n", m, n, kk, bad);
    delete a;
    delete b;
    delete c;
    }

void runView(u32 m, u32 kk)
    {
    u32 n = (u32)129;
    u32 lda = kk + (u32)9;
    u32 ldb = kk + (u32)3;
    u32 ldc = (u32)2 * n;
    simd: float* a = new float[(m + (u32)3) * lda];
    simd: float* b = new float[n * ldb];
    simd: float* c = new float[(u32)5 + m * ldc];
    u32 st = (u32)4242;
    for (u32 i = (u32)0; i < (m + (u32)3) * lda; i++) a[i] = rnd(&st);
    for (u32 i = (u32)0; i < n * ldb; i++) b[i] = rnd(&st);
    for (u32 i = (u32)0; i < (u32)5 + m * ldc; i++) c[i] = 7.0;
    mmView(a, b, c, m, kk, lda, ldb);
    u32 bad = (u32)0;
    for (u32 i = (u32)0; i < m; i++) : serial
        for (u32 j = (u32)0; j < n; j++)
            if (!same(c[(u32)5 + i * ldc + (u32)2 * j], ref(a, (u32)3 * lda + (u32)2, lda, b, (u32)0, (u32)1, ldb, i, j, kk, false)))
                bad = bad + (u32)1;
    // The elements between C's (the odd columns, and the offset) are not
    // written.
    for (u32 i = (u32)0; i < (u32)5; i++) : serial
        if (c[i] != 7.0)
            bad = bad + (u32)1;
    for (u32 i = (u32)0; i < m; i++) : serial
        for (u32 j = (u32)0; j < n; j++)
            if (c[(u32)5 + i * ldc + (u32)2 * j + (u32)1] != 7.0)
                bad = bad + (u32)1;
    Stdio.printf("view     %ux%ux%u: %u differ\n", m, n, kk, bad);
    delete a;
    delete b;
    delete c;
    }

void runF64(u32 m, u32 n, u32 kk)
    {
    simd: double* a = new double[m * kk + (u32)16];
    simd: double* b = new double[kk * n + (u32)16];
    simd: double* c = new double[m * n + (u32)16];
    u32 st = (u32)99;
    for (u32 i = (u32)0; i < m * kk; i++) a[i] = (double)rnd(&st) * (1.0 + (double)rnd(&st) / 4096.0);
    for (u32 i = (u32)0; i < kk * n; i++) b[i] = (double)rnd(&st) * (1.0 + (double)rnd(&st) / 4096.0);
    mmF64(a, b, c, m, n, kk);
    u32 bad = (u32)0;
    for (u32 i = (u32)0; i < m; i++) : serial
        for (u32 j = (u32)0; j < n; j++)
            {
            double s = 0.0;
            for (u32 k = (u32)0; k < kk; k++) :goal(accuracy)
                {
                double p = a[i * kk + k] * b[k * n + j];
                s = s + p;
                }
            if (*(u64*)&s != *(u64*)&c[i * n + j])
                bad = bad + (u32)1;
            }
    Stdio.printf("f64      %ux%ux%u: %u differ\n", m, n, kk, bad);
    delete a;
    delete b;
    delete c;
    }

i32 main(void)
    {
    gStrict = Platform.env(String.withCString("XC_MM_STRICT")).byteLength() > (u32)0;
    runF32((u32)1, (u32)1, (u32)1);
    runF32((u32)64, (u32)64, (u32)64);
    runF32((u32)63, (u32)65, (u32)64);
    runF32((u32)65, (u32)63, (u32)129);
    runF32((u32)257, (u32)130, (u32)63);
    runF32((u32)127, (u32)257, (u32)7);
    runF32((u32)40, (u32)50, (u32)0);
    runF32((u32)300, (u32)200, (u32)520);
    runView((u32)65, (u32)77);
    runF64((u32)65, (u32)129, (u32)63);
    runF64((u32)200, (u32)100, (u32)257);
    return 0;
    }
