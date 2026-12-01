// tensor_matmul_skinny — tensor<T, 2>.matmul on skinny shapes (#914): m or n
// up to 8, the weight through a transposed view (a [out, in] matrix used as
// in x out, read with no copy), A skinny and B skinny, f32 and f64, views
// with an offset and a wider row stride. Every element is checked bit for
// bit against the sum in k order from +0.0, a multiply and an add each
// rounded. The shapes fit an Atari ST's 4 MB.
//xtc-na: xt6502, m68k — tensors are not available on the 6502; on the ST the products and their checks outrun the simulator's time limit, and a failed allocation there is #925
#import "Stdio.xc"

u32 gSeed;

f32 rnd(void)
    {
    gSeed = gSeed * 1664525 + 1013904223;
    return (f32)(gSeed >> 8) / 16777216.0 - 0.5;
    }

void fill32(tensor<f32, 2> t)
    {
    for (u64 i = 0; i < t.shape(0); i++) : serial
        for (u64 j = 0; j < t.shape(1); j++) : serial
            t[i, j] = rnd();
    }

void fill64(tensor<f64, 2> t)
    {
    for (u64 i = 0; i < t.shape(0); i++) : serial
        for (u64 j = 0; j < t.shape(1); j++) : serial
            t[i, j] = (f64)rnd() * (1.0d + (f64)rnd() / 4096.0d);
    }

u32 check32(tensor<f32, 2> c, tensor<f32, 2> a, tensor<f32, 2> b)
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

u32 check64(tensor<f64, 2> c, tensor<f64, 2> a, tensor<f64, 2> b)
    {
    u32 bad = 0;
    for (u64 i = 0; i < c.shape(0); i++) : serial
        for (u64 j = 0; j < c.shape(1); j++) : serial
            {
            f64 s = 0.0d;
            for (u64 k = 0; k < a.shape(1); k++) : serial
                s = s + a[i, k] * b[k, j];
            f64 g = c[i, j];
            if (*(u64*)&s != *(u64*)&g)
                bad++;
            }
    return bad;
    }

// x [m, k] times W^T, W stored [n, k].
void wt32(u64 m, u64 n, u64 kk)
    {
    tensor<f32, 2> x = new tensor<f32, 2>(m, kk);
    tensor<f32, 2> w = new tensor<f32, 2>(n, kk);
    fill32(x);
    fill32(w);
    tensor<f32, 2> b = w.transpose();
    tensor<f32, 2> c = x.matmul(b);
    Stdio.printf("f32 x.W^T %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, check32(c, x, b));
    }

void wt64(u64 m, u64 n, u64 kk)
    {
    tensor<f64, 2> x = new tensor<f64, 2>(m, kk);
    tensor<f64, 2> w = new tensor<f64, 2>(n, kk);
    fill64(x);
    fill64(w);
    tensor<f64, 2> b = w.transpose();
    tensor<f64, 2> c = x.matmul(b);
    Stdio.printf("f64 x.W^T %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, check64(c, x, b));
    }

// A tall [m, k] times a skinny [k, n] (n up to 8).
void tall32(u64 m, u64 n, u64 kk)
    {
    tensor<f32, 2> a = new tensor<f32, 2>(m, kk);
    tensor<f32, 2> b = new tensor<f32, 2>(kk, n);
    fill32(a);
    fill32(b);
    tensor<f32, 2> c = a.matmul(b);
    Stdio.printf("f32 tall %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, check32(c, a, b));
    }

// A view with an offset and a wider row stride, into a destination view.
void views32(u64 m, u64 n, u64 kk)
    {
    tensor<f32, 2> xs = new tensor<f32, 2>(m + 3, kk + 5);
    tensor<f32, 2> ws = new tensor<f32, 2>(n + 2, kk + 7);
    tensor<f32, 2> cs = new tensor<f32, 2>(m + 1, n + 4);
    fill32(xs);
    fill32(ws);
    tensor<f32, 2> x = xs[2..m + 2, 3..kk + 3];
    tensor<f32, 2> b = ws[1..n + 1, 4..kk + 4].transpose();
    tensor<f32, 2> c = cs[1..m + 1, 2..n + 2];
    c.matmul(x, b);
    Stdio.printf("f32 views %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, check32(c, x, b));
    }

i32 main(void)
    {
    gSeed = 1;
    for (u64 m = 1; m <= 8; m++) : serial
        wt32(m, 300, 517);
    wt32(1, 1024, 200);
    wt32(8, 257, 513);
    wt64(1, 400, 300);
    wt64(5, 129, 513);
    tall32(600, 1, 300);
    tall32(777, 3, 300);
    tall32(1500, 8, 64);
    views32(3, 200, 300);
    views32(1, 1000, 130);
    return 0;
    }
