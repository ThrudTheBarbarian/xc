//xtc-flags: target=arm64 --par-style=auto
// par_overlap_reduce.xc: a written par block with a reduction, run on arrays
// that overlap (#942): its items run in order on the serial path and fold
// into the sum in item order, so the sum and the array are the plain loop's.
#import "Stdio.xc"
#import "Par.xc"
u32 buf[400];
u32 run(u32* outp, u32* inp, u32 n)
    {
    u32 s = (u32)0;
    par :reduce(+ s)
        {
        for (u32 i in 0..n)
            {
            u32 v = inp[i];
            for (u32 j in 0..4)
                v = v * (u32)3 + j;
            outp[i] = v;
            s = s + v;
            }
        }
    return s;
    }
u32 plain(u32* outp, u32* inp, u32 n)
    {
    u32 s = (u32)0;
    for (u32 i in 0..n) : serial
        {
        u32 v = inp[i];
        for (u32 j in 0..4)
            v = v * (u32)3 + j;
        outp[i] = v;
        s = s + v;
        }
    return s;
    }
i32 main(void)
    {
    for (u32 i in 0..400) : serial buf[i] = i;
    u32 a = run(&buf[1], &buf[0], (u32)300);
    u32 ha = buf[150] + buf[299];
    for (u32 i in 0..400) : serial buf[i] = i;
    u32 b = plain(&buf[1], &buf[0], (u32)300);
    u32 hb = buf[150] + buf[299];
    Stdio.printf("%s %u %u %u %u\n", a == b && ha == hb ? "same" : "DIFFERENT", a, b, ha, hb);
    return 0;
    }
