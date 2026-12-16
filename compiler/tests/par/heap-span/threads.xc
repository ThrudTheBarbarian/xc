// The heap-array table of heap-span-webgpu.sh's program in a program that
// starts threads (#1544): two threads allocate and free arrays of 64 KB or
// more while the main thread does too, so the table's updates take the
// heap's lock, then a par block over two arrays it writes.
#import "Stdio.xc"
#import "Thread.xc"
#import "Par.xc"

#define M 20000

class Churn : Object
{
    u32 seed;
    double sum;
    void run(void)
    {
        for (u32 r in 0..(u32)200) : serial
        {
            float* t = new float[M];
            for (u32 i in 0..M) : serial t[i] = (float)((i + seed + r) % (u32)7);
            sum = sum + (double)t[(r * (u32)37) % (u32)M];
            delete t;
        }
    }
}

i32 main(void)
{
    Churn* x = new Churn();
    x.seed = (u32)1;
    Churn* y = new Churn();
    y.seed = (u32)2;
    Thread* tx = Thread.spawn(&x.run);
    Thread* ty = Thread.spawn(&y.run);
    float* keep = (float*)0;
    for (u32 r in 0..(u32)100) : serial
    {
        float* t = new float[M];
        t[0] = (float)r;
        if (r == (u32)50) keep = t; else delete t;
    }
    tx.join();
    ty.join();
    float* f = new float[M];
    float* g = new float[M];
    for (u32 i in 0..M) : serial { f[i] = (float)(i % (u32)10); g[i] = 1.0f; }
    par floats
    {
        for (u32 i in 0..M)
        {
            g[i] = g[i] + f[i] * 3.0f;
            f[i] = f[i] + keep[0];
        }
    }
    double sf = 0.0; double sg = 0.0;
    for (u32 i in 0..M) : serial { sf = sf + (double)f[i]; sg = sg + (double)g[i]; }
    Stdio.printf("threads %.1f %.1f f %.1f g %.1f\n", x.sum, y.sum, sf, sg);
    return 0;
}
