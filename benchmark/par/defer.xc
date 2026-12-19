// defer.xc <pattern> [floats] [rounds]: GPU blocks that may defer (#1692),
// in one of four patterns, timed per round:
//   single:  one block, then a read of its output (nothing to hide a wait
//            behind: what deferring costs on its own);
//   chain:   two dependent blocks, then a read of the second's output;
//   overlap: one block, host work, then a read of its output;
//   indep:   two independent blocks, then a read of both.
// The blocks of a pattern are kept apart, so it measures what it names: the
// chain's second block reads its neighbour's result (b[i + 1]), which needs the
// whole first block done, and the independent pair runs over different
// lengths; written as plain neighbours, par fusion made each pair one block.
// Prints "<checksum> <best_us> <first_us>" as the other par benchmarks do:
// the best of three passes' time per round, and the first pass's. Run by
// benchmark/par/defer_run.py with XC_PAR_DEFER=0 and =1, or two compilers'
// builds against each other.
#import "Stdio.xc"
#import "Par.xc"
#import "../src/include/bench_time.xc"

f32 host(f32* p, u32 n)
{
    // Host work while a deferred block may still run: passes over an array of
    // its own, nothing the blocks touch.
    f32 s = 0.0f;
    for (u32 r = 0; r < (u32)4; r++)
        for (u32 i = 0; i < n; i++)
            s = s + p[i] * 0.5f;
    return s;
}

u32 num(u8* s)
{
    u32 v = 0;
    for (u32 k = 0; s[k] != 0; k++)
        v = v * (u32)10 + (u32)(s[k] - 48);
    return v;
}

i32 main(i32 argc, u8** argv)
{
    u32 pat = (u32)0;                               // 'c'hain
    if (argc > 1 && argv[1][0] == (u8)115)          // 's'ingle
        pat = (u32)3;
    else if (argc > 1 && argv[1][0] == (u8)111)     // 'o'verlap
        pat = (u32)1;
    else if (argc > 1 && argv[1][0] == (u8)105)     // 'i'ndep
        pat = (u32)2;
    u32 n = argc > 2 ? num(argv[2]) : (u32)(1024 * 1024);
    u32 rounds = argc > 3 ? num(argv[3]) : (u32)10;
    f32* a = new f32[n];
    f32* b = new f32[n];
    f32* c = new f32[n];
    f32* d = new f32[n];
    f32* h = new f32[n];
    for (u32 i = 0; i < n; i++) { a[i] = (f32)(i % (u32)1000) * 0.001f; h[i] = (f32)(i % (u32)7); }
    f32 chk = 0.0f;      // the blocks' outputs read back
    f32 hs = 0.0f;       // the host work's, so it is not optimised away
    i64 best = (i64)1 << 60;
    i64 first = (i64)0;
    for (u32 pass = 0; pass < (u32)3; pass++)
    {
        i64 t0 = bench_now_us();
        for (u32 r = 0; r < rounds; r++)
        {
            f32 k = (f32)r * 0.25f;
            if (pat == (u32)0)
            {
                par defer_chain_one { for (u32 i in 0..n) b[i] = a[i] * 1.5f + k; }
                par defer_chain_two { for (u32 i in 0..n - (u32)1) c[i] = b[i + (u32)1] * 0.5f + 1.0f; }
                chk = chk + c[r % n];
            }
            else if (pat == (u32)1)
            {
                par defer_overlap { for (u32 i in 0..n) b[i] = a[i] * 2.0f - k; }
                hs = hs + host(h, n);
                chk = chk + b[r % n];
            }
            else if (pat == (u32)3)
            {
                par defer_single { for (u32 i in 0..n) b[i] = a[i] * 1.5f + k; }
                chk = chk + b[r % n];
            }
            else
            {
                par defer_indep_one { for (u32 i in 0..n) b[i] = a[i] + k; }
                par defer_indep_two { for (u32 i in 0..n - (u32)1) d[i] = a[i] * k; }
                chk = chk + b[r % n] + d[r % n];
            }
        }
        i64 us = (bench_now_us() - t0) / (i64)rounds;
        if (pass == (u32)0) first = us;
        if (us < best) best = us;
    }
    Stdio.printf("%d %lld %lld\n", (i32)(chk * 1000.0f) + (i32)hs, best, first);
    return 0;
}
