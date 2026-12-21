// stencil — par blocks that cannot be fused, run back to back (#862): each
// block reads its neighbours in the array the block before it wrote (i - 1,
// i + 1), so no two fuse, and nothing runs between them. Two shapes:
//
//   chain  three blocks (b from a, c from b, a from c), then the host reads a;
//   steps  a time-step loop of two blocks, STEPS times, then the host reads.
//
// Over SIZE u32 elements in heap arrays (the default 16M is 64 MB an array).
// Built with -fno-par-chain, the blocks run as separate runs, for comparison.
// Prints "<checksum> <chain_best_us> <steps_best_us> <chain_first_us>"; the
// checksum is exact (integer arithmetic) wherever the blocks run.
#import "Stdio.xc"
#import "Par.xc"
#import "../src/include/bench_time.xc"

#ifndef SIZE
#define SIZE (16 * 1024 * 1024)
#endif
#ifndef STEPS
#define STEPS 20
#endif
#ifndef REPS
#define REPS 6
#endif

i32 main(void)
{
    u32* a = new u32[SIZE];
    u32* b = new u32[SIZE];
    u32* c = new u32[SIZE];
    for (u32 i in 0..SIZE)
    {
        a[i] = (i * (u32)2654435761) % (u32)1000;
        b[i] = (u32)0;
        c[i] = (u32)0;
    }
    u64 sum = (u64)0;
    i64 chainBest = (i64)0;
    i64 chainFirst = (i64)0;
    i64 stepsBest = (i64)0;
    u32 last = SIZE - (u32)1;
    for (u32 rep in 0..REPS)
    {
        i64 t0 = bench_now_us();
        par first
        {
            for (u32 i in 0..SIZE)
                b[i] = a[i] * (u32)3 + (u32)1;
        }
        par second
        {
            for (u32 i in 1..SIZE)
                c[i] = b[i - (u32)1] + b[i];
        }
        par third
        {
            for (u32 i in 0..last)
                a[i] = c[i + (u32)1] % (u32)997;
        }
        sum = sum + (u64)a[SIZE / (u32)2] + (u64)a[(u32)7];
        i64 t1 = bench_now_us();
        if (rep == (u32)0)
            chainFirst = t1 - t0;
        if (rep == (u32)0 || t1 - t0 < chainBest)
            chainBest = t1 - t0;

        i64 t2 = bench_now_us();
        for (u32 t in 0..STEPS)
        {
            par step
            {
                for (u32 i in 1..SIZE)
                    c[i] = (a[i - (u32)1] + b[i]) % (u32)10007;
            }
            par back
            {
                for (u32 i in 0..last)
                    b[i] = (c[i + (u32)1] + t) % (u32)10009;
            }
        }
        sum = sum + (u64)b[SIZE / (u32)3] + (u64)c[(u32)11];
        i64 t3 = bench_now_us();
        if (rep == (u32)0 || t3 - t2 < stepsBest)
            stepsBest = t3 - t2;
    }
    for (u32 i in 0..SIZE)
        sum = sum + (u64)a[i] + (u64)b[i] + (u64)c[i];
    Stdio.printf("%llu %lld %lld %lld\n", sum, chainBest, stepsBest, chainFirst);
    return 0;
}
