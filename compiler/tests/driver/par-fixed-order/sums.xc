#import "Foundation.xc"
#import "Par.xc"

// tests/driver/par-fixed-order.sh: float sums and a product under
// :goal(accuracy) over values of very different magnitudes (an item adding
// twice, a size that is no multiple of 256), printed as their bits, then the
// first sum computed by hand in the documented order: each 256-item chunk by
// the stride-halving tree, the chunks by the same tree. A second block's body
// ends some items early with `continue`.
i32 main()
    {
    i64 n = 1000003;
    f64* a = new f64[n];
    f32* b = new f32[n];
    for (i64 i = 0; i < n; i++)
        {
        i64 k = (i * 7919) % 1009;
        f64 v = (f64)(k - 504) * 0.001;
        if (k % 97 == 0)
            v = v * 1.0e12;
        a[i] = v;
        b[i] = (f32)(1.0 + v * 1.0e-9);
        }
    f64 s = 0.0;
    f64 s2 = 0.5;
    f32 sf = (f32)0.0;
    f64 pr = 1.0;
    par sums :reduce(+ s) :reduce(+ s2) :reduce(+ sf) :reduce(* pr) :goal(accuracy)
        {
        for (i64 i in 0..n)
            {
            s += a[i];
            s2 += a[i] * 0.5;
            if (i % 3 == 0)
                s2 += 1.0e-7;
            sf += b[i] * (f32)0.001;
            pr *= 1.0 + a[i] * 1.0e-15;
            }
        }
    f64 sk = 0.0;
    par skips :reduce(+ sk) :goal(accuracy)
        {
        for (i64 i in 0..n)
            {
            sk += a[i];
            if (i % 7 == 0)
                continue;
            sk += a[i] * 1.0e-3;
            }
        }
    Stdio.printf("%016lx %016lx %08x %016lx %016lx\n", *(u64*)(pointer)&s, *(u64*)(pointer)&s2, *(u32*)(pointer)&sf, *(u64*)(pointer)&pr,
                 *(u64*)(pointer)&sk);
    i64 nc = (n + 255) / 256;
    f64* parts = new f64[nc];
    f64 lv[256];
    for (i64 c = 0; c < nc; c++)
        {
        i64 m = n - c * 256 < 256 ? n - c * 256 : 256;
        for (i64 j = 0; j < m; j++)
            lv[j] = a[c * 256 + j];
        parts[c] = Par.chunkTreeAddF64(&lv[0], (u32)m);
        }
    f64 t = 0.0 + Par.treeAddF64(parts, (u64)nc);
    Stdio.printf("by hand %016lx: %s\n", *(u64*)(pointer)&t, *(u64*)(pointer)&t == *(u64*)(pointer)&s ? "the same" : "DIFFERENT");
    return 0;
    }
