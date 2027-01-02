#import "Foundation.xc"
#import "Par.xc"
#import "Math.xc"
// tests/driver/par-subnormals.sh (#2118 part 4): float multiplication,
// division, square root and an add of a subnormal product, under
// :goal(accuracy), over values of every class (subnormals, tiny and huge
// normals, any bits), against the same operations in a serial loop on the
// CPU. A device that flushes subnormals to zero is not given the block; one
// that runs it gives the CPU's bits. Prints each operation's count of
// values that differ (NaNs are equal), then where the block ran.
u32 gSeed = (u32)12345;
u32 rnd()
    {
    gSeed = gSeed * (u32)1664525 + (u32)1013904223;
    return gSeed;
    }
i64 differ(f32* x, f32* y, i64 n)
    {
    u32* a = (u32*)(pointer)x;
    u32* b = (u32*)(pointer)y;
    i64 bad = 0;
    for (i64 i in 0..n) : serial
        {
        bool an = (a[i] & (u32)0x7fffffff) > (u32)0x7f800000;
        bool bn = (b[i] & (u32)0x7fffffff) > (u32)0x7f800000;
        if (a[i] != b[i] && !(an && bn))
            bad = bad + 1;
        }
    return bad;
    }
i32 main()
    {
    i64 n = 1 << 18;
    f32* a = new f32[n];
    f32* b = new f32[n];
    u32* ua = (u32*)(pointer)a;
    u32* ub = (u32*)(pointer)b;
    for (i64 i in 0..n) : serial
        {
        u32 k = (u32)(i % 8);
        u32 r = rnd();
        u32 s = rnd();
        if (k == (u32)0) { ua[i] = r & (u32)0x807fffff; ub[i] = (s & (u32)0x3fffffff) | (u32)0x3f000000; }
        else if (k == (u32)1) { ua[i] = (r & (u32)0x80ffffff) | (u32)0x00800000; ub[i] = (s & (u32)0x007fffff) | (u32)0x3f000000; }
        else if (k == (u32)2) { ua[i] = (r & (u32)0x807fffff) | (u32)0x01000000; ub[i] = (s & (u32)0x007fffff) | (u32)0x4b000000; }
        else if (k == (u32)3) { ua[i] = (r & (u32)0x807fffff) | (u32)0x7e800000; ub[i] = (s & (u32)0x007fffff) | (u32)0x3e800000; }
        else { ua[i] = r; ub[i] = s; }
        }
    f32* m = new f32[n];
    f32* d = new f32[n];
    f32* q = new f32[n];
    f32* p = new f32[n];
    par sub :goal(accuracy)
        {
        for (i64 i in 0..n)
            {
            m[i] = a[i] * b[i];
            d[i] = a[i] / b[i];
            q[i] = Math.sqrt(a[i] < (f32)0.0 ? -a[i] : a[i]);
            p[i] = a[i] + b[i] * (f32)1.0e-38;
            }
        }
    // A block whose only float operation is a comparison (a bool result):
    // -0x1p-130 < 0.0 is true, and false where the subnormal reads as zero.
    bool* lt = new bool[n];
    par cmp :goal(accuracy)
        {
        for (i64 i in 0..n)
            lt[i] = a[i] < (f32)0.0;
        }
    i64 ltBad = 0;
    for (i64 i in 0..n) : serial
        if (lt[i] != (a[i] < (f32)0.0))
            ltBad = ltBad + 1;
    f32* m0 = new f32[n];
    f32* d0 = new f32[n];
    f32* q0 = new f32[n];
    f32* p0 = new f32[n];
    for (i64 i in 0..n) : serial
        {
        m0[i] = a[i] * b[i];
        d0[i] = a[i] / b[i];
        q0[i] = Math.sqrt(a[i] < (f32)0.0 ? -a[i] : a[i]);
        p0[i] = a[i] + b[i] * (f32)1.0e-38;
        }
    Stdio.printf("mul %ld\ndiv %ld\nsqrt %ld\naddmul %ld\nless %ld\n", differ(m, m0, n), differ(d, d0, n), differ(q, q0, n), differ(p, p0, n), ltBad);
    Array* on = Par.ranOn("sub");
    for (u32 i = (u32)0; i < on.count(); i++)
        Stdio.printf("sub ran on %s\n", ((String*)on.get(i)).cString());
    Array* onc = Par.ranOn("cmp");
    for (u32 i = (u32)0; i < onc.count(); i++)
        Stdio.printf("cmp ran on %s\n", ((String*)onc.get(i)).cString());
    return 0;
    }
