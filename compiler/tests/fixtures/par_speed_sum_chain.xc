// par_speed_sum_chain — a :goal(speed) sum of products in a par block, which
// the compiler unrolls: every step must be the same kind, so each sum is
// either the fused chain (fmaf at each step) or the separate one (multiply,
// then add), wherever the block runs. On x86-64 with FMA the unrolled copies
// once mixed the two.
//xtc-na: xt6502, m68k, arm9, wasm32 — no page-aligned helper there
#import "Stdio.xc"
#import "Par.xc"

float fmaf(float a, float b, float c);

void dots(simd: float* a, simd: float* b, simd: float* c, u32 n, u32 kk)
    {
    par dot :grid(n, (u32)1) :goal(speed)
        {
        float s = 0.0;
        for (u32 k = (u32)0; k < kk; k++)
            s = s + a[k] * b[k * n + par.x];
        c[par.y * n + par.x] = s;
        }
    }

i32 main(void)
    {
    u32 n = (u32)256;
    u32 kk = (u32)64;
    simd: float* a = new float[64];
    simd: float* b = new float[16384];
    simd: float* c = new float[256];
    u32 st = (u32)12345;
    for (u32 i = (u32)0; i < kk; i++)
        {
        st = st * (u32)1664525 + (u32)1013904223;
        a[i] = (float)(st >> 8) / 16777216.0 - 0.5;
        }
    for (u32 i = (u32)0; i < kk * n; i++)
        {
        st = st * (u32)1664525 + (u32)1013904223;
        b[i] = (float)(st >> 8) / 16777216.0 - 0.5;
        }
    dots(a, b, c, n, kk);
    u32 bad = (u32)0;
    for (u32 j = (u32)0; j < n; j++) : serial
        {
        float f = 0.0;
        float u = 0.0;
        for (u32 k = (u32)0; k < kk; k++) :goal(accuracy)
            {
            f = fmaf(a[k], b[k * n + j], f);
            float p = a[k] * b[k * n + j];
            u = u + p;
            }
        float got = c[j];
        if (*(u32*)&got != *(u32*)&f && *(u32*)&got != *(u32*)&u)
            bad = bad + (u32)1;
        }
    Stdio.printf("%u of %u sums are neither the fused nor the unfused chain\n", bad, n);
    return 0;
    }
