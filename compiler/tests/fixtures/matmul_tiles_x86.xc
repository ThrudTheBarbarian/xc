//xtc-na: arm64,arm9,m68k,xt6502,win64,wasm32 — x86-64's own hashes (its loop multiplies then adds, unfused); matmul_tiles.xc is the arm64 one
// matmul_tiles_x86.xc — dense matrix multiplies large enough for the matrix
// driver (ParGemm.xc), which cuts C into tiles and runs them on the par
// runtime's threads: M, N and K of 1, 63, 64, 65, 257 and others, square and
// not, so that the last tile down and across is short, with row strides wider
// than the rows. Each element is still the loop's chain in k order, so the
// hashes are the loops' (built with -fno-matmul), whatever the thread count
// (XC_PAR_THREADS) and the vector tier (XC_SIMD). The 200 x 200 x 200 product
// has a NaN in the last row of A only, so only the last row of tiles declines:
// the loop then writes all of C, and every element, the NaN's payload too, is
// the loop's.
#import "Stdio.xc"
#import "Par.xc"
void gemm32(float* a, float* b, float* c, u32 m, u32 n, u32 kk, u32 lda, u32 ldb, u32 ldc)
    {
    for (u32 i = (u32)0; i < m; i++)
        for (u32 j = (u32)0; j < n; j++)
            {
            float s = 0.0;
            for (u32 k = (u32)0; k < kk; k++)
                s = s + a[i * lda + k] * b[k * ldb + j];
            c[i * ldc + j] = s;
            }
    }
void gemm64(double* a, double* b, double* c, u32 m, u32 n, u32 kk, u32 lda, u32 ldb, u32 ldc)
    {
    for (u32 i = (u32)0; i < m; i++)
        for (u32 j = (u32)0; j < n; j++)
            {
            double s = 0.0d;
            for (u32 k = (u32)0; k < kk; k++)
                s = s + a[i * lda + k] * b[k * ldb + j];
            c[i * ldc + j] = s;
            }
    }
u32 rng(u32* st)
    {
    u32 x = *st;
    x = x ^ (x << (u32)13); x = x ^ (x >> (u32)17); x = x ^ (x << (u32)5);
    *st = x;
    return x;
    }
// raw bits: mostly ordinary values, sometimes a special one
u32 bits32(u32* st)
    {
    u32 r = rng(st);
    u32 sel = r % (u32)16;
    if (sel == (u32)0) return (u32)$00000000;       // +0
    if (sel == (u32)1) return (u32)$00000123;       // denormal
    if (sel == (u32)2) return (u32)$80000000;       // -0
    if (sel == (u32)3) return (u32)$80654321;       // negative denormal
    u32 e = (u32)110 + (rng(st) % (u32)36);         // exponents near 1
    return (rng(st) & (u32)$807FFFFF) | (e << (u32)23);
    }
u64 bits64(u32* st)
    {
    u32 r = rng(st);
    u32 sel = r % (u32)16;
    if (sel == (u32)0) return (u64)$0000000000000000;
    if (sel == (u32)1) return (u64)$0000000000012345;
    if (sel == (u32)2) return (u64)$8000000000000000;
    u64 e = (u64)(1000 + (rng(st) % (u32)40));
    u64 m = ((u64)rng(st) << (u64)32 | (u64)rng(st)) & (u64)$800FFFFFFFFFFFFF;
    return m | (e << (u64)52);
    }

i32 main(i32 argc, u8** argv)
    {
    u32 st = (u32)12345;
    // M N K: 1 row; 63, 64, 65 rows; tiles short down and across; K past
    // the kernels' k blocks; the last two below the driver's size, one call.
    u32 shapes[33] = {1,4100,1100, 63,700,300, 64,1030,257, 65,513,600, 257,65,300,
                      300,1100,70, 129,129,513, 520,600,64, 200,200,200, 63,64,65, 64,64,64};
    for (u32 t = (u32)0; t < (u32)11; t++)
        {
        u32 m = shapes[t * (u32)3]; u32 n = shapes[t * (u32)3 + (u32)1]; u32 kk = shapes[t * (u32)3 + (u32)2];
        u32 pad = t % (u32)3;               // strides wider than the rows
        u32 lda = kk + pad; u32 ldb = n + pad * (u32)2; u32 ldc = n + pad;
        u32 asz = m * lda + (u32)1; u32 bsz = (kk + (u32)1) * ldb + (u32)1; u32 csz = m * ldc + (u32)1;
        float* a = new float[asz]; float* b = new float[bsz]; float* c = new float[csz];
        u32* ab = (u32*)a; u32* bb = (u32*)b; u32* cb = (u32*)c;
        for (u32 i = (u32)0; i < asz; i++) ab[i] = bits32(&st);
        for (u32 i = (u32)0; i < bsz; i++) bb[i] = bits32(&st);
        for (u32 i = (u32)0; i < csz; i++) cb[i] = (u32)$DEADBEEF;
        // the 200 x 200 x 200 product: a NaN in A's last row
        if (t == (u32)8)
            ab[(m - (u32)1) * lda + (u32)7] = (u32)$7FC01234;
        gemm32(a, b, c, m, n, kk, lda, ldb, ldc);
        u32 h = (u32)2166136261;
        for (u32 i = (u32)0; i < csz; i++) h = (h ^ cb[i]) * (u32)16777619;
        double* a2 = new double[asz]; double* b2 = new double[bsz]; double* c2 = new double[csz];
        u64* ab2 = (u64*)a2; u64* bb2 = (u64*)b2; u64* cb2 = (u64*)c2;
        for (u32 i = (u32)0; i < asz; i++) ab2[i] = bits64(&st);
        for (u32 i = (u32)0; i < bsz; i++) bb2[i] = bits64(&st);
        for (u32 i = (u32)0; i < csz; i++) cb2[i] = (u64)$DEADBEEFDEADBEEF;
        if (t == (u32)8)
            ab2[(m - (u32)1) * lda + (u32)7] = (u64)$7FF8000000001234;
        gemm64(a2, b2, c2, m, n, kk, lda, ldb, ldc);
        u64 h2 = (u64)1469598103934665603;
        for (u32 i = (u32)0; i < csz; i++) h2 = (h2 ^ cb2[i]) * (u64)1099511628211;
        Stdio.printf("%2u %3ux%4ux%4u f32 %08x f64 %016llx\n", t, m, n, kk, h, h2);
        delete a; delete b; delete c; delete a2; delete b2; delete c2;
        }
    return 0;
    }
