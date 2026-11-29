// matmul_nan_blocks.xc — a NaN inside a matrix kernel's block (#799).
//
// A recognised matrix-multiply nest runs on a kernel (SME, AMX or NEON) when
// it can; whichever runs, a NaN anywhere in C hands the product back to the
// loops, so the NaN that comes out is the one the loops make. Here the NaN
// sits in the middle of a 32x32 f32 block and a 16x16 f64 block (AMX's), with
// two different payloads meeting in one sum, so the operand order shows.
#import "Stdio.xc"

void gemm32(float* a, float* b, float* c, u32 m, u32 n, u32 kk)
    {
    for (u32 i = (u32)0; i < m; i++)
        for (u32 j = (u32)0; j < n; j++)
            {
            float s = 0.0;
            for (u32 k = (u32)0; k < kk; k++)
                s = s + a[i * kk + k] * b[k * n + j];
            c[i * n + j] = s;
            }
    }

void gemm64(double* a, double* b, double* c, u32 m, u32 n, u32 kk)
    {
    for (u32 i = (u32)0; i < m; i++)
        for (u32 j = (u32)0; j < n; j++)
            {
            double s = 0.0;
            for (u32 k = (u32)0; k < kk; k++)
                s = s + a[i * kk + k] * b[k * n + j];
            c[i * n + j] = s;
            }
    }

i32 main(void)
    {
    u32 m = (u32)40; u32 n = (u32)36; u32 kk = (u32)8;
    float* a = new float[m * kk]; float* b = new float[kk * n]; float* c = new float[m * n];
    for (u32 i = (u32)0; i < m * kk; i++) a[i] = (float)(i % (u32)7) * 0.25;
    for (u32 i = (u32)0; i < kk * n; i++) b[i] = (float)(i % (u32)5) * 0.5;
    ((u32*)a)[20 * 8 + 3] = (u32)$7FC01234;      // row 20, k 3
    ((u32*)b)[5 * 36 + 9] = (u32)$7FC05678;      // k 5, column 9
    gemm32(a, b, c, m, n, kk);
    u32 h = (u32)2166136261;
    for (u32 i = (u32)0; i < m * n; i++) h = (h ^ ((u32*)c)[i]) * (u32)16777619;
    Stdio.printf("f32 c[20][9] %08x c[20][0] %08x c[0][9] %08x c[1][1] %08x all %08x\n",
                 ((u32*)c)[20 * 36 + 9], ((u32*)c)[20 * 36], ((u32*)c)[9], ((u32*)c)[37], h);

    u32 m2 = (u32)20; u32 n2 = (u32)18;
    double* a2 = new double[m2 * kk]; double* b2 = new double[kk * n2]; double* c2 = new double[m2 * n2];
    for (u32 i = (u32)0; i < m2 * kk; i++) a2[i] = (double)(i % (u32)7) * 0.25;
    for (u32 i = (u32)0; i < kk * n2; i++) b2[i] = (double)(i % (u32)5) * 0.5;
    ((u64*)a2)[10 * 8 + 3] = (u64)$7FF8000000001234;   // row 10, k 3
    ((u64*)b2)[5 * 18 + 4] = (u64)$7FF8000000005678;   // k 5, column 4
    gemm64(a2, b2, c2, m2, n2, kk);
    u64 h2 = (u64)1469598103934665603;
    for (u32 i = (u32)0; i < m2 * n2; i++) h2 = (h2 ^ ((u64*)c2)[i]) * (u64)1099511628211;
    Stdio.printf("f64 c[10][4] %016llx c[10][0] %016llx c[0][4] %016llx all %016llx\n",
                 ((u64*)c2)[10 * 18 + 4], ((u64*)c2)[10 * 18], ((u64*)c2)[4], h2);
    return 0;
    }
