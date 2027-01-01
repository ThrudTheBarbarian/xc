// One-row products on the GPU, timed one call at a time (#2189): decode's
// shape, x [1, 2048] f32 by a bf16 weight [1024, 2048], in the k order and
// in the 64 lanes. Each call's result is read before the next call, so a
// call's time is all of it: binding, the kernel and the wait. Prints the
// median of 200 calls (after 20 not counted) and a hash of the result's bits.
#import "Stdio.xc"
#import "Inference.xc"
#import "MonotonicClock.xc"

u32 gSeed;
f32 rnd(void)
    {
    gSeed = gSeed * (u32)1664525 + (u32)1013904223;
    return (f32)(gSeed >> 8) / 16777216.0 - 0.5;
    }

i64 median(i64* v, i64 n)
    {
    for (i64 i = (i64)1; i < n; i = i + (i64)1)
        for (i64 j = i; j > (i64)0 && v[j - (i64)1] > v[j]; j = j - (i64)1)
            {
            i64 t = v[j];
            v[j] = v[j - (i64)1];
            v[j - (i64)1] = t;
            }
    return v[n / (i64)2];
    }

i32 main(void)
    {
    u64 k = (u64)2048;
    u64 n = (u64)1024;
    i64 reps = (i64)200;
    gSeed = (u32)5;
    tensor<f32, 2> x = new tensor<f32, 2>(1, k);
    for (u64 j = (u64)0; j < k; j = j + (u64)1)
        x[0, j] = rnd();
    tensor<bf16, 2> w = new tensor<bf16, 2>(n, k);
    for (u64 o = (u64)0; o < n; o = o + (u64)1)
        for (u64 j = (u64)0; j < k; j = j + (u64)1)
            w[o, j] = (bf16)(rnd() * 0.05);
    tensor<f32, 2> c = new tensor<f32, 2>(1, n);
    i64* t = new i64[reps];
    for (u32 sp = (u32)0; sp < (u32)2; sp = sp + (u32)1)
        {
        bool speed = sp == (u32)1;
        f32 seen = 0.0;
        for (i64 r = (i64)-20; r < reps; r = r + (i64)1)
            {
            i64 t0 = MonotonicClock.monotonicNanos();
            Inference.linear(c, x, w, speed);
            seen = seen + c[0, r >= (i64)0 ? (u64)r % n : (u64)0];
            i64 t1 = MonotonicClock.monotonicNanos();
            if (r >= (i64)0)
                t[r] = t1 - t0;
            }
        u64 h = (u64)1469598103934665603;
        for (u64 o = (u64)0; o < n; o = o + (u64)1)
            {
            f32 v = c[0, o];
            h = (h ^ (u64)*(u32*)&v) * (u64)1099511628211;
            }
        Stdio.printf("%s bits %016lx\n", speed ? "lanes" : "kord ", h);
        Stdio.printf("%s median_us %ld\n", speed ? "lanes" : "kord ", median(t, reps) / (i64)1000);
        if (seen != seen)
            Stdio.printf("nan\n");
        }
    return 0;
    }
