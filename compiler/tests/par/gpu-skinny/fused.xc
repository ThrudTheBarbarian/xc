// A par block of goal speed over few rows with a transposed weight (its rows
// C's columns, contiguous along k): on Metal the skinny kernel's row form
// with one fused multiply-add a step. Run with XC_PAR=gpu, every element must
// be the fused chain in k order from +0.0, bit for bit (gpu-skinny.sh).
#import "Stdio.xc"
#import "Par.xc"

float fmaf(float a, float b, float c);

float rnd(u32* st)
    {
    st[0] = st[0] * (u32)1664525 + (u32)1013904223;
    return (float)(st[0] >> 8) / 16777216.0 - 0.5;
    }

void mmFastT(simd: float* a, simd: float* w, simd: float* c, u32 m, u32 n, u32 kk)
    {
    par mm_fast_t :grid(n, m) :goal(speed)
        {
        float s = 0.0;
        for (u32 k = (u32)0; k < kk; k++)
            s = s + a[par.y * kk + k] * w[par.x * kk + k];
        c[par.y * n + par.x] = s;
        }
    }

void one(u32 m, u32 n, u32 kk, u32* st)
    {
    simd: float* a = new float[m * kk + (u32)16];
    simd: float* w = new float[n * kk + (u32)16];
    simd: float* c = new float[m * n + (u32)16];
    for (u32 i = (u32)0; i < m * kk; i++)
        a[i] = rnd(st);
    for (u32 i = (u32)0; i < n * kk; i++)
        w[i] = rnd(st);
    mmFastT(a, w, c, m, n, kk);
    u32 bad = (u32)0;
    for (u32 i = (u32)0; i < m; i++)
        for (u32 j = (u32)0; j < n; j++)
            {
            float s = 0.0;
            for (u32 k = (u32)0; k < kk; k++)
                s = fmaf(a[i * kk + k], w[j * kk + k], s);
            if (*(u32*)&s != *(u32*)&c[i * n + j])
                bad++;
            }
    Stdio.printf("fused wT %ux%ux%u: %u differ\n", m, n, kk, bad);
    delete a;
    delete w;
    delete c;
    }

i32 main(void)
    {
    u32 st = (u32)5;
    one((u32)1, (u32)3, (u32)1, &st);
    one((u32)1, (u32)300, (u32)67, &st);
    one((u32)1, (u32)2051, (u32)1030, &st);
    one((u32)3, (u32)300, (u32)67, &st);
    one((u32)8, (u32)257, (u32)1030, &st);
    return 0;
    }
