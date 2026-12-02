// tensor_mx_matmul.xc — matrix products with block-scaled (mx) operands: an
// mx operand multiplies as its exact values, decoded block by block into
// f32 (f64 beside an f64 operand), and the product is tensor<f32, 2>'s
// matmul. Checked against a triple loop over element reads in k order from
// +0.0, each multiply and add rounded (the unit's goal is accuracy), at
// sizes the calling thread runs and sizes the par runtime runs as tiles (the
// CPU's threads or a GPU): an mxfp8 left operand, a transposed mxfp4 right
// operand (blocked down its columns, the dimension the product sums), both
// mx, an f64 product, and a product written into an mx destination through
// a slice (each block encoded from the product's values, against xc's
// scale rule applied to the reference).
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"

u32 gSeed;
u32 gBad;

f32 next(void)
    {
    gSeed = gSeed * 1103515245 + 12345;
    return (f32)((i32)((gSeed >> 8) & 1023) - 512) / 64.0;
    }

tensor<f32, 2> source(u64 r, u64 c)
    {
    tensor<f32, 2> a = new tensor<f32, 2>(r, c);
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            a[i, j] = next();
    return a;
    }

// The reference product of two f32 matrices: k order from +0.0.
tensor<f32, 2> product(tensor<f32, 2> a, tensor<f32, 2> b)
    {
    u64 m = a.shape(0);
    u64 kk = a.shape(1);
    u64 n = b.shape(1);
    tensor<f32, 2> c = new tensor<f32, 2>(m, n);
    for (u64 i = 0; i < m; i++) : serial
        for (u64 j = 0; j < n; j++) : serial
            {
            f32 s = 0.0;
            for (u64 k = 0; k < kk; k++) : serial
                s = s + a[i, k] * b[k, j];
            c[i, j] = s;
            }
    return c;
    }

tensor<f64, 2> product64(tensor<f64, 2> a, tensor<f64, 2> b)
    {
    u64 m = a.shape(0);
    u64 kk = a.shape(1);
    u64 n = b.shape(1);
    tensor<f64, 2> c = new tensor<f64, 2>(m, n);
    for (u64 i = 0; i < m; i++) : serial
        for (u64 j = 0; j < n; j++) : serial
            {
            f64 s = 0.0;
            for (u64 k = 0; k < kk; k++) : serial
                s = s + a[i, k] * b[k, j];
            c[i, j] = s;
            }
    return c;
    }

void same(tensor<f32, 2> got, tensor<f32, 2> want)
    {
    for (u64 i = 0; i < want.shape(0); i++) : serial
        for (u64 j = 0; j < want.shape(1); j++) : serial
            if (got[i, j] != want[i, j])
                gBad = gBad + 1;
    }

void report(u8* what)
    {
    Stdio.printf("%s: %d mismatches\n", what, (i32)gBad);
    gBad = 0;
    }

// The scale exponent X of a block of E4M3 elements whose largest magnitude
// is amax: 2^X the power of two at or above amax * (1 / 448) in f32, amax
// at least 1e-4. Then E4M3's value nearest s >= 0 (a tie to the even
// pattern, saturating at 448).
i32 scaleExp(f64 amax)
    {
    f32 a = (f32)amax;
    if (a < (f32)0.0001)
        a = 0.0001;
    f32 inv = (f32)(1.0 / 448.0);
    f64 sf = (f64)(a * inv);
    i32 x = -127;
    f64 p = 1.0;
    for (i32 k = 0; k < 127; k++) : serial
        p = p / 2.0;
    while (x < 127 && p < sf)
        {
        p = p * 2.0;
        x = x + 1;
        }
    return x;
    }

f64 nearestE4M3(f64 s)
    {
    f64 best = 0.0;
    u32 bestP = 0;
    for (u32 p = 1; p < 127; p++) : serial
        {
        u32 e = p >> 3;
        u32 m = p & 7;
        f64 v = (f64)m / 512.0;
        if (e != 0)
            v = (1.0 + (f64)m / 8.0) * (e >= 7 ? (f64)(1 << (e - 7)) : 1.0 / (f64)(1 << (7 - e)));
        f64 d = s - v;
        if (d < 0.0)
            d = -d;
        f64 db = s - best;
        if (db < 0.0)
            db = -db;
        if (d < db || (d == db && (p & 1) == 0 && (bestP & 1) != 0))
            {
            best = v;
            bestP = p;
            }
        }
    return best;
    }

// c (mxfp8) against the product `want`: each row's blocks of 32 scaled by
// 2^X from scaleExp, and every element the nearest E4M3 value.
void sameMx(tensor<mxfp8, 2> c, tensor<f32, 2> want)
    {
    tensor<u8, 2> sc = c.scales();
    for (u64 i = 0; i < want.shape(0); i++) : serial
        for (u64 b0 = 0; b0 < want.shape(1); b0 = b0 + 32) : serial
            {
            u64 n = want.shape(1) - b0;
            if (n > 32)
                n = 32;
            f64 amax = 0.0;
            for (u64 q = 0; q < n; q++) : serial
                {
                f64 a = (f64)want[i, b0 + q];
                if (a < 0.0)
                    a = -a;
                if (a > amax)
                    amax = a;
                }
            i32 e = scaleExp(amax);
            if ((i32)sc[i, b0 / 32] != e + 127)
                gBad = gBad + 1;
            f64 x = 1.0;
            for (i32 k = 0; k < e; k++) : serial
                x = x * 2.0;
            for (i32 k = e; k < 0; k++) : serial
                x = x / 2.0;
            for (u64 q = 0; q < n; q++) : serial
                {
                f64 v = (f64)want[i, b0 + q];
                f64 r = nearestE4M3(v < 0.0 ? -v / x : v / x) * x;
                if (v < 0.0)
                    r = -r;
                if ((f64)c[i, b0 + q] != r)
                    gBad = gBad + 1;
                }
            }
    }

tensor<f32, 2> reads8(tensor<mxfp8, 2> q)
    {
    tensor<f32, 2> g = new tensor<f32, 2>(q.shape(0), q.shape(1));
    for (u64 i = 0; i < q.shape(0); i++) : serial
        for (u64 j = 0; j < q.shape(1); j++) : serial
            g[i, j] = q[i, j];
    return g;
    }

tensor<f32, 2> reads4t(tensor<mx<f4, 32, axis: 0>, 2> q)
    {
    tensor<f32, 2> g = new tensor<f32, 2>(q.shape(0), q.shape(1));
    for (u64 i = 0; i < q.shape(0); i++) : serial
        for (u64 j = 0; j < q.shape(1); j++) : serial
            g[i, j] = q[i, j];
    return g;
    }

void run(u64 m, u64 kk, u64 n)
    {
    Stdio.printf("%d x %d x %d\n", (i32)m, (i32)kk, (i32)n);
    tensor<f32, 2> a = source(m, kk);
    tensor<f32, 2> b = source(kk, n);
    tensor<f32, 2> bt = source(n, kk);
    tensor<mxfp8, 2> qa = (tensor<mxfp8, 2>)a;
    tensor<mxfp4, 2> qbt = (tensor<mxfp4, 2>)bt;
    tensor<mx<f4, 32, axis: 0>, 2> qb = qbt.transpose();
    tensor<f32, 2> ra = reads8(qa);
    tensor<f32, 2> rb = reads4t(qb);

    same(qa.matmul(b), product(ra, b));
    report("mx left");
    same(a.matmul(qb), product(a, rb));
    report("mx right, transposed");
    same(qa.matmul(qb), product(ra, rb));
    report("both mx");

    tensor<f64, 2> b64 = new tensor<f64, 2>(kk, n);
    tensor<f64, 2> ra64 = new tensor<f64, 2>(m, kk);
    for (u64 i = 0; i < kk; i++) : serial
        for (u64 j = 0; j < n; j++) : serial
            b64[i, j] = (f64)b[i, j] * 1.0000001;
    for (u64 i = 0; i < m; i++) : serial
        for (u64 j = 0; j < kk; j++) : serial
            ra64[i, j] = (f64)ra[i, j];
    tensor<f64, 2> p64 = qa.matmul(b64);
    tensor<f64, 2> w64 = product64(ra64, b64);
    for (u64 i = 0; i < m; i++) : serial
        for (u64 j = 0; j < n; j++) : serial
            if (p64[i, j] != w64[i, j])
                gBad = gBad + 1;
    report("f64");

    // Into an mx destination through a slice of whole blocks.
    tensor<mxfp8, 2> c = new tensor<mxfp8, 2>(m, n);
    c[.., ..] = qa.matmul(b);
    sameMx(c, product(ra, b));
    report("into mx");
    }

i32 main(void)
    {
    gSeed = 7;
    run(5, 40, 9);
    run(64, 64, 64);
    run(65, 129, 63);
    return 0;
    }
