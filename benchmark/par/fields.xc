// fields.xc <pattern> [items] [rounds]: blocks over an array of 64-byte
// particles that use some fields each (#146), timed per round, in one of four
// patterns:
//   drift:     x += vx, nothing on the host between rounds (what each form
//              keeps on the GPU decides it: plain keeps whole particles,
//              sliced the field written);
//   driftread: the same, the host reading one particle after each round (so
//              what a run kept comes back each round);
//   chain:     y += vy then vy += ay, a chain of two blocks, nothing on the
//              host between rounds;
//   wide:      a block that uses most of each particle (no sliced form: the
//              control, which must not move).
// Integer fields, so the checksum is exact on every device. Prints
// "<checksum> <best_us> <first_us>" as the other par benchmarks do: the best
// of three passes' time per round, and the first pass's. Run by
// benchmark/par/fields_run.py with XC_PAR_SLICE=0 and =1.
#import "Stdio.xc"
#import "Par.xc"
#import "../src/include/bench_time.xc"

struct Particle { i32 x; i32 y; i32 z; i32 vx; i32 vy; i32 vz; i32 ax; i32 ay; i32 az; i32 m; i32 q; i32 t; i64 id; i64 pad; }

u32 num(u8* s)
{
    u32 v = 0;
    for (u32 k = 0; s[k] != 0; k++)
        v = v * (u32)10 + (u32)(s[k] - 48);
    return v;
}

i32 main(i32 argc, u8** argv)
{
    u32 pat = (u32)0;                               // 'd'rift
    if (argc > 1 && argv[1][0] == (u8)100 && argv[1][5] == (u8)114)   // 'driftr'ead
        pat = (u32)1;
    else if (argc > 1 && argv[1][0] == (u8)99)      // 'c'hain
        pat = (u32)2;
    else if (argc > 1 && argv[1][0] == (u8)119)     // 'w'ide
        pat = (u32)3;
    u32 n = argc > 2 ? num(argv[2]) : (u32)(1024 * 1024);
    u32 rounds = argc > 3 ? num(argv[3]) : (u32)10;
    Particle* ps = new Particle[n];
    for (u32 i = 0; i < n; i++)
    {
        ps[i].x = (i32)(i % (u32)1000); ps[i].y = (i32)(i % (u32)777); ps[i].z = (i32)(i % (u32)555);
        ps[i].vx = (i32)(i % (u32)5) - 2; ps[i].vy = (i32)(i % (u32)3) - 1; ps[i].vz = (i32)(i % (u32)7) - 3;
        ps[i].ax = (i32)(i % (u32)2); ps[i].ay = (i32)(i % (u32)3) - 1; ps[i].az = 0;
        ps[i].m = (i32)(i % (u32)9) + 1; ps[i].q = (i32)(i % (u32)4); ps[i].t = 0;
        ps[i].id = (i64)i; ps[i].pad = 0;
    }
    i64 chk = 0;
    i64 best = (i64)1 << 60;
    i64 first = (i64)0;
    for (u32 pass = 0; pass < (u32)3; pass++)
    {
        i64 t0 = bench_now_us();
        for (u32 r = 0; r < rounds; r++)
        {
            if (pat == (u32)0)
            {
                par fields_drift { for (u32 i in 0..n) ps[i].x = ps[i].x + ps[i].vx; }
            }
            else if (pat == (u32)1)
            {
                par fields_driftread { for (u32 i in 0..n) ps[i].x = ps[i].x + ps[i].vx; }
                chk = chk + (i64)ps[r % n].x;
            }
            else if (pat == (u32)2)
            {
                par fields_fall { for (u32 i in 0..n) ps[i].y = ps[i].y + ps[i].vy; }
                par fields_kick { for (u32 i in 0..n) ps[i].vy = ps[i].vy + ps[i].ay; }
            }
            else
            {
                par fields_wide
                {
                    for (u32 i in 0..n)
                        ps[i].t = ps[i].x + ps[i].y + ps[i].z + ps[i].vx + ps[i].vy + ps[i].vz + ps[i].ax + ps[i].ay
                                + ps[i].az + ps[i].m + ps[i].q + (i32)ps[i].id + (i32)ps[i].pad;
                }
            }
        }
        i64 us = (bench_now_us() - t0) / (i64)rounds;
        if (pass == (u32)0) first = us;
        if (us < best) best = us;
    }
    for (u32 i = 0; i < n; i = i + (u32)97)
        chk = chk + (i64)ps[i].x * 3 + (i64)ps[i].y * 5 + (i64)ps[i].vy * 7 + (i64)ps[i].t;
    Stdio.printf("%lld %lld %lld\n", chk, best, first);
    return 0;
}
