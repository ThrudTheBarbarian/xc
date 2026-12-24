//xtc-na: xt6502, m68k — tensors of bytes past the small targets' memory
// tensor_matmul_int8.xc — matmul of tensor<i8, 2> and tensor<u8, 2> into
// tensor<i32, 2> (#154): a.matmul(b) for the four signedness pairs and
// c.matmul(a, b) into an i32 tensor, each element checked against the same
// sum by hand. Where the target has int8 kernels (x86-64) the products call
// them; everywhere else the loop runs.
#import "Stdio.xc"

u32 gSeed;
u32 nextBits(void)
    {
    gSeed = gSeed * (u32)1103515245 + (u32)12345;
    return (gSeed >> (u32)16) & (u32)255;
    }

i32 check(u8* what, tensor<i32, 2> c, tensor<i8, 2> as, tensor<u8, 2> au, tensor<i8, 2> bs, tensor<u8, 2> bu,
          bool sa, bool sb, u64 m, u64 n, u64 kk)
    {
    i32 bad = 0;
    u32 sum = (u32)0;
    for (u64 i = 0; i < m; i++)
        for (u64 j = 0; j < n; j++)
            {
            i64 s = 0;
            for (u64 k = 0; k < kk; k++)
                {
                i64 x = sa ? (i64)as[i, k] : (i64)au[i, k];
                i64 y = sb ? (i64)bs[k, j] : (i64)bu[k, j];
                s = s + x * y;
                }
            if (c[i, j] != (i32)s)
                bad = bad + 1;
            sum = sum * (u32)31 + (u32)c[i, j];
            }
    Stdio.printf("%s %lux%lux%lu: %s %u\n", what, m, n, kk, bad == 0 ? "ok" : "WRONG", sum);
    return bad;
    }

i32 run(u64 m, u64 n, u64 kk)
    {
    tensor<i8, 2> as = new tensor<i8, 2>(m, kk);
    tensor<u8, 2> au = new tensor<u8, 2>(m, kk);
    tensor<i8, 2> bs = new tensor<i8, 2>(kk, n);
    tensor<u8, 2> bu = new tensor<u8, 2>(kk, n);
    for (u64 i = 0; i < m; i++)
        for (u64 k = 0; k < kk; k++)
            {
            u32 r = nextBits();
            as[i, k] = (i8)r;
            au[i, k] = (u8)r;
            }
    for (u64 k = 0; k < kk; k++)
        for (u64 j = 0; j < n; j++)
            {
            u32 r = nextBits();
            bs[k, j] = (i8)r;
            bu[k, j] = (u8)r;
            }
    i32 bad = 0;
    tensor<i32, 2> c = as.matmul(bs);
    bad = bad + check("s8 x s8", c, as, au, bs, bu, true, true, m, n, kk);
    c = as.matmul(bu);
    bad = bad + check("s8 x u8", c, as, au, bs, bu, true, false, m, n, kk);
    c = au.matmul(bs);
    bad = bad + check("u8 x s8", c, as, au, bs, bu, false, true, m, n, kk);
    tensor<i32, 2> d = new tensor<i32, 2>(m, n);
    d.matmul(au, bu);
    bad = bad + check("u8 x u8 into", d, as, au, bs, bu, false, false, m, n, kk);
    return bad;
    }

i32 main(void)
    {
    gSeed = (u32)2026;
    i32 bad = run(5, 37, 19);
    bad = bad + run(40, 70, 300);
    return bad == 0 ? 0 : 1;
    }
