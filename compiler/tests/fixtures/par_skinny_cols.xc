// par_skinny_cols — the skinny product with a column-contiguous weight
// (#927): x [m, k] times W [k, n] read where it lies, W's outputs
// contiguous. Every m from 1 to 8; outputs that do not fill a run of the
// kernel (n 37, 80, 131, 4103) and k 1, 13 and 517; W a view with a wider row
// stride and an offset, into an output view; NaN, infinity and -0 among x
// and the weight. Every element must be the sum in k order from +0.0 of x
// times W, a multiply and an add each rounded, bit for bit.
//xtc-na: xt6502, m68k — tensors are not available on the 6502; on the ST the products and their checks outrun the simulator's time limit (#925)
#import "Stdio.xc"

u32 gSeed;

f32 rnd(void)
    {
    gSeed = gSeed * 1664525 + 1013904223;
    return (f32)(gSeed >> 8) / 16777216.0 - 0.5;
    }

void fill(tensor<f32, 2> t)
    {
    for (u64 i = 0; i < t.shape(0); i++) : serial
        for (u64 j = 0; j < t.shape(1); j++) : serial
            t[i, j] = rnd();
    }

u32 check(tensor<f32, 2> c, tensor<f32, 2> a, tensor<f32, 2> b)
    {
    u32 bad = 0;
    for (u64 i = 0; i < c.shape(0); i++) : serial
        for (u64 j = 0; j < c.shape(1); j++) : serial
            {
            f32 s = 0.0;
            for (u64 k = 0; k < a.shape(1); k++) : serial
                s = s + a[i, k] * b[k, j];
            f32 g = c[i, j];
            if (*(u32*)&s != *(u32*)&g)
                bad++;
            }
    return bad;
    }

// x [m, k] times W [k, n], both whole tensors.
u32 plain(u64 m, u64 n, u64 kk)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(m, kk);
    tensor<f32, 2> w = new tensor<f32, 2>(kk, n);
    fill(x);
    fill(w);
    tensor<f32, 2> c = x.matmul(w);
    return check(c, x, w);
    }

// W a view with an offset and rows 5 elements further apart than n, into
// an output view; with `special`, NaN, infinity and -0 among x and W.
u32 viewed(u64 m, u64 n, u64 kk, bool special)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(m, kk);
    tensor<f32, 2> ws = new tensor<f32, 2>(kk + 2, n + 5);
    tensor<f32, 2> cs = new tensor<f32, 2>(m + 1, n + 4);
    fill(x);
    fill(ws);
    tensor<f32, 2> w = ws[1..kk + 1, 3..n + 3];
    tensor<f32, 2> c = cs[1..m + 1, 2..n + 2];
    if (special)
        {
        f32 z = 0.0;
        f32 inf = 1.0 / z;
        f32 nan = z / z;
        x[0, 1] = nan;
        x[m - 1, 2] = -z;
        w[0, 1] = inf;
        w[2, 2] = nan;
        w[1, 5] = -z;
        w[3, n - 1] = -inf;
        }
    c.matmul(x, w);
    return check(c, x, w);
    }

i32 main(void)
    {
    gSeed = 11;
    u64 ns[3] = {37, 80, 131};
    u64 ks[3] = {1, 13, 517};
    for (u64 m = 1; m <= 8; m++) : serial
        {
        u32 bad = 0;
        u32 runs = 0;
        for (u32 ni = 0; ni < 3; ni++) : serial
            for (u32 ki = 0; ki < 3; ki++) : serial
                {
                bad = bad + plain(m, ns[ni], ks[ki]);
                runs++;
                }
        Stdio.printf("m %u: %u products, %u differ\n", (u32)m, runs, bad);
        }
    u32 bad = 0;
    for (u64 m = 1; m <= 8; m++) : serial
        {
        bad = bad + viewed(m, 131, 29, false);
        bad = bad + viewed(m, 70, 29, true);
        }
    Stdio.printf("views and specials: %u differ\n", bad);
    // wide enough for the kernel on every target (x86-64 keeps fewer than
    // 64 outputs a thread on the tiles), and to split over the threads
    bad = 0;
    for (u64 m = 1; m <= 8; m++) : serial
        bad = bad + plain(m, 4103, 13);
    Stdio.printf("m 1-8 x 4103 x 13: %u differ\n", bad);
    Stdio.printf("2x4100x300: %u differ\n", plain(2, 4100, 300));
    return 0;
    }
