// evict.xc — kept arrays given back when the device runs short (#1800).
// fill4 writes four 4 MB arrays once, each kept on the GPU in its own
// binding slot (16 MB); fill1 then writes one 8 MB array at binding 1, three
// times, checked each time. Under XC_PAR_DEVICE_CAP=18874368 (18 MB) the
// 8 MB does not fit beside the three kept arrays the run does not bind, so
// the one used longest ago goes back to the host first. fill4's arrays are
// checked at the end: the ones given back and the ones still kept must all
// hold what fill4 wrote. (A fill4 run after fill1 would need fill1's 8 MB
// slot and three 4 MB ones, past the cap with nothing left to give back,
// and run on the CPU.)
#import "Stdio.xc"
#import "Par.xc"

#define N (1024 * 1024)

u32 check(u32* p, u32 n, u32 k, u32 r)
{
    u32 bad = 0;
    for (u32 i = 0; i < n; i++)
        if (p[i] != i * k + r)
            bad++;
    return bad;
}

i32 main(void)
{
    u32* a = new u32[N];
    u32* b = new u32[N];
    u32* c = new u32[N];
    u32* d = new u32[N];
    u32* y = new u32[N * 2];
    u32 bad = 0;
    par evict_fill4
    {
        for (u32 i in 0..N)
        {
            a[i] = i * 3;
            b[i] = i * 5;
            c[i] = i * 7;
            d[i] = i * 11;
        }
    }
    for (u32 r = 0; r < 3; r++)
    {
        u32 add = r;
        par evict_fill1
        {
            for (u32 i in 0..N * 2)
                y[i] = i * 13 + add;
        }
        bad = bad + check(y, N * 2, 13, r);
    }
    bad = bad + check(a, N, 3, 0) + check(b, N, 5, 0) + check(c, N, 7, 0) + check(d, N, 11, 0);
    Stdio.printf("values wrong %u\n", bad);
    return 0;
}
