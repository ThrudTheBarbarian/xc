#import "Foundation.xc"
#import "Par.xc"
// tests/driver/par-fixed-order-gpu.sh (#2118): f32 sums and a product under
// :goal(accuracy) over sizes around the 256-item groups and past 65535
// workgroups, printed as bits, then where the block ran. The data is exact on
// any device (integers over powers of two), so a CPU and a GPU are given the
// same values.
void one(f32* a, i64 n)
    {
    f32 s = (f32)0.0;
    f32 s2 = (f32)0.25;
    f32 p = (f32)1.0;
    par sums :reduce(+ s) :reduce(+ s2) :reduce(* p) :goal(accuracy)
        {
        for (i64 i in 0..n)
            {
            s += a[i];
            s2 += a[i] * (f32)0.5;
            p *= (f32)1.0 + a[i] * (f32)1.0e-7;
            }
        }
    Stdio.printf("n=%ld %08x %08x %08x\n", n, *(u32*)(pointer)&s, *(u32*)(pointer)&s2, *(u32*)(pointer)&p);
    }
i32 main()
    {
    i64 big = 256 * 70000 + 5;
    f32* a = new f32[big];
    for (i64 i = 0; i < big; i++)
        {
        i64 k = (i * 7919) % 1009;
        // Exact on any device: an integer over a power of two.
        f32 v = (f32)(k - 504) / (f32)1024.0;
        if (k % 97 == 0)
            v = v * (f32)1048576.0;
        a[i] = v;
        }
    i64 sizes[8];
    sizes[0] = 1; sizes[1] = 255; sizes[2] = 256; sizes[3] = 257; sizes[4] = 65536 + 3; sizes[5] = 100003; sizes[6] = 256 * 256 * 3 + 17; sizes[7] = big;
    for (u32 j = (u32)0; j < (u32)8; j++)
        one(a, sizes[j]);
    Array* on = Par.ranOn("sums");
    for (u32 i = (u32)0; i < on.count(); i++)
        Stdio.printf("sums ran on %s\n", ((String*)on.get(i)).cString());
    return 0;
    }
