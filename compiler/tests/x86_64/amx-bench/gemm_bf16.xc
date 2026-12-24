// gemm_bf16.xc — bf16 GEMM timing (#154): bf16 products summed in f32, n x n
// x n, best of R runs, for the exact nest (the default goal) and the one under
// :goal(speed). GFLOPS = 2 n^3 / time. The tier comes from the environment
// (XC_MATMUL_KERNEL, XC_SIMD; XC_MATMUL_NOTE names it). Sizes on the command
// line, else 256 1024 2048.
#import "Stdio.xc"
#import "MonotonicClock.xc"

void mmExact(bf16* a, bf16* b, float* c, u32 m, u32 n, u32 kk)
    {
    for (u32 i = (u32)0; i < m; i++)
        for (u32 j = (u32)0; j < n; j++)
            {
            float s = 0.0;
            for (u32 k = (u32)0; k < kk; k++)
                s = s + (float)a[i * kk + k] * (float)b[k * n + j];
            c[i * n + j] = s;
            }
    }

void mmSpeed(bf16* a, bf16* b, float* c, u32 m, u32 n, u32 kk)
    {
    for (u32 i = (u32)0; i < m; i++) :goal(speed)
        for (u32 j = (u32)0; j < n; j++)
            {
            float s = 0.0;
            for (u32 k = (u32)0; k < kk; k++)
                s = s + (float)a[i * kk + k] * (float)b[k * n + j];
            c[i * n + j] = s;
            }
    }

void bench(u32 n, bool speed)
    {
    bf16* a = new bf16[n * n];
    bf16* b = new bf16[n * n];
    float* c = new float[n * n];
    for (u32 i = (u32)0; i < n * n; i++)
        {
        a[i] = (bf16)((float)((i * (u32)7) % (u32)17) - 8.0);
        b[i] = (bf16)((float)((i * (u32)13) % (u32)19) * 0.25 - 2.0);
        }
    i32 reps = n <= (u32)512 ? 20 : (n <= (u32)1024 ? 5 : 2);
    i64 best = (i64)0;
    for (i32 r = 0; r < reps; r++)
        {
        i64 t0 = MonotonicClock.monotonicNanos();
        if (speed)
            mmSpeed(a, b, c, n, n, n);
        else
            mmExact(a, b, c, n, n, n);
        i64 t = MonotonicClock.monotonicNanos() - t0;
        if (best == (i64)0 || t < best)
            best = t;
        }
    double sum = 0.0d;
    for (u32 i = (u32)0; i < n * n; i++)
        sum = sum + (double)c[i];
    double ops = 2.0d * (double)n * (double)n * (double)n;
    Stdio.printf("bf16 %s n=%u %.3f ms %.1f GFLOPS sum %.6e\n", speed ? "speed" : "exact", n, (double)best / 1.0e6d,
                 ops / (double)best, sum);
    delete a;
    delete b;
    delete c;
    }

i32 main(i32 argc, u8** argv)
    {
    for (i32 g = 0; g < 2; g++)
        {
        bool speed = g == 1;
        if (argc <= 1)
            {
            bench((u32)256, speed);
            bench((u32)1024, speed);
            bench((u32)2048, speed);
            continue;
            }
        for (i32 i = 1; i < argc; i++)
            {
            u32 n = (u32)0;
            for (u8* p = argv[i]; *p >= (u8)'0' && *p <= (u8)'9'; p = p + 1)
                n = n * (u32)10 + (u32)(*p - (u8)'0');
            if (n > (u32)0)
                bench(n, speed);
            }
        }
    return 0;
    }
