// A block CUDA can run in one shot or cut into tiles, run 30 times: auto
// times both the way the loop sees them and keeps the faster (#1895).
#import "Stdio.xc"
#import "Par.xc"
#define N 16777216
i32 main(void)
    {
    float* a = new float[N];
    float* b = new float[N];
    for (u32 i = 0; i < N; i++) { a[i] = (float)(i % 100); b[i] = 0.0f; }
    for (u32 r = 0; r < 30; r++)
    par step
    {
        for (u32 i in 0..N)
            b[i] = a[i] * 2.0f + b[i];
    }
    Stdio.printf("%d %d\n", (i32)b[12345], (i32)b[N - 1]);
    return 0;
    }
