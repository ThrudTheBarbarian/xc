// gemm_int8.xc — int8 GEMM timing (#154): u8 x s8 summed in i32, n x n x n,
// best of R runs. GOPS = 2 n^3 / time. The tier comes from the environment
// (XC_MATMUL_KERNEL, XC_SIMD; XC_MATMUL_NOTE names it). Sizes on the command
// line, else 256 1024 2048.
#import "Stdio.xc"
#import "MonotonicClock.xc"

void mm(u8* a, i8* b, i32* c, u32 m, u32 n, u32 kk)
    {
    for (u32 i = (u32)0; i < m; i++)
        for (u32 j = (u32)0; j < n; j++)
            {
            i32 s = 0;
            for (u32 k = (u32)0; k < kk; k++)
                s = s + (i32)a[i * kk + k] * (i32)b[k * n + j];
            c[i * n + j] = s;
            }
    }

void bench(u32 n)
    {
    u8* a = new u8[n * n];
    i8* b = new i8[n * n];
    i32* c = new i32[n * n];
    for (u32 i = (u32)0; i < n * n; i++)
        {
        a[i] = (u8)((i * (u32)7) & (u32)255);
        b[i] = (i8)((i * (u32)13) & (u32)255);
        }
    i32 reps = n <= (u32)512 ? 20 : (n <= (u32)1024 ? 5 : 2);
    i64 best = (i64)0;
    for (i32 r = 0; r < reps; r++)
        {
        i64 t0 = MonotonicClock.monotonicNanos();
        mm(a, b, c, n, n, n);
        i64 t = MonotonicClock.monotonicNanos() - t0;
        if (best == (i64)0 || t < best)
            best = t;
        }
    u32 sum = (u32)0;
    for (u32 i = (u32)0; i < n * n; i++)
        sum = sum * (u32)31 + (u32)c[i];
    double ops = 2.0d * (double)n * (double)n * (double)n;
    Stdio.printf("int8 n=%u %.3f ms %.1f GOPS check %u\n", n, (double)best / 1.0e6d, ops / (double)best, sum);
    delete a;
    delete b;
    delete c;
    }

i32 main(i32 argc, u8** argv)
    {
    if (argc <= 1)
        {
        bench((u32)256);
        bench((u32)1024);
        bench((u32)2048);
        return 0;
        }
    for (i32 i = 1; i < argc; i++)
        {
        u32 n = (u32)0;
        for (u8* p = argv[i]; *p >= (u8)'0' && *p <= (u8)'9'; p = p + 1)
            n = n * (u32)10 + (u32)(*p - (u8)'0');
        if (n > (u32)0)
            bench(n);
        }
    return 0;
    }
