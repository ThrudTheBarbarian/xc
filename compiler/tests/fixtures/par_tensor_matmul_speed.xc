// par_tensor_matmul_speed — tensor<T, 2>.matmul in a file whose goal is
// speed. Each element is the sum in k order from +0.0; a step may fuse its
// multiply into its add. Where the product runs decides which: a GPU and
// arm64's matrix kernels fuse every step, x86-64's kernel never does. With
// XC_MM_STRICT=fused (or =separate) every element must be that chain bit for
// bit; without it, either chain, or any mix of the two, is within the sum's
// rounding error, and that is what is checked.
//xtc-na: xt6502 — tensors are not available there
//xtc-na: m68k, wasm32 — their C libraries have no fmaf
#goal speed
#import "Stdio.xc"
#import "Platform.xc"

f32 fmaf(f32 a, f32 b, f32 c);
f64 fma(f64 a, f64 b, f64 c);

u32 gSeed;
u32 gStrict;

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

bool same32(f32 x, f32 y)
    {
    return *(u32*)&x == *(u32*)&y;
    }

bool same64(f64 x, f64 y)
    {
    return *(u64*)&x == *(u64*)&y;
    }

// The elements of c that are neither the fused nor the separate chain (with
// XC_MM_STRICT, not the one it names), or past the rounding error.
u32 check32(tensor<f32, 2> c, tensor<f32, 2> a, tensor<f32, 2> b)
    {
    u32 bad = 0;
    for (u64 i = 0; i < c.shape(0); i++) : serial
        for (u64 j = 0; j < c.shape(1); j++) : serial
            {
            f32 f = 0.0;
            f32 s = 0.0;
            f32 t = 0.0;
            for (u64 k = 0; k < a.shape(1); k++) :goal(accuracy)
                {
                f32 x = a[i, k];
                f32 y = b[k, j];
                f = fmaf(x, y, f);
                f32 p = x * y;
                s = s + p;
                t = t + (p < 0.0 ? -p : p);
                }
            f32 got = c[i, j];
            bool ok = gStrict == 1 ? same32(got, f) : gStrict == 2 ? same32(got, s) : false;
            if (gStrict == 0)
                {
                f32 d = got - s;
                ok = same32(got, f) || same32(got, s)
                     || (d < 0.0 ? -d : d) <= t * (f32)(a.shape(1) + 1) * 0.00000012;
                }
            if (!ok)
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
            f64 f = 0.0d;
            f64 s = 0.0d;
            f64 t = 0.0d;
            for (u64 k = 0; k < a.shape(1); k++) :goal(accuracy)
                {
                f64 x = a[i, k];
                f64 y = b[k, j];
                f = fma(x, y, f);
                f64 p = x * y;
                s = s + p;
                t = t + (p < 0.0d ? -p : p);
                }
            f64 got = c[i, j];
            bool ok = gStrict == 1 ? same64(got, f) : gStrict == 2 ? same64(got, s) : false;
            if (gStrict == 0)
                {
                f64 d = got - s;
                ok = same64(got, f) || same64(got, s)
                     || (d < 0.0d ? -d : d) <= t * (f64)(a.shape(1) + 1) * 0.00000000000000023d;
                }
            if (!ok)
                bad++;
            }
    return bad;
    }

void plain32(u64 m, u64 n, u64 kk)
    {
    tensor<f32, 2> a = new tensor<f32, 2>(m, kk);
    tensor<f32, 2> b = new tensor<f32, 2>(kk, n);
    fill32(a);
    fill32(b);
    tensor<f32, 2> c = a.matmul(b);
    Stdio.printf("f32 %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, check32(c, a, b));
    }

void views32(u64 m, u64 n, u64 kk)
    {
    tensor<f32, 2> at = new tensor<f32, 2>(kk + 2, m + 3);
    fill32(at);
    tensor<f32, 2> a = at[1..1 + kk, 3..3 + m].transpose();
    tensor<f32, 2> wb = new tensor<f32, 2>(kk, n + 9);
    fill32(wb);
    tensor<f32, 2> b = wb[.., 4..4 + n];
    tensor<f32, 2> ct = new tensor<f32, 2>(n, m);
    tensor<f32, 2> c = ct.transpose();
    c.matmul(a, b);
    Stdio.printf("f32 view %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, check32(c, a, b));
    }

void plain64(u64 m, u64 n, u64 kk)
    {
    tensor<f64, 2> a = new tensor<f64, 2>(m, kk);
    tensor<f64, 2> b = new tensor<f64, 2>(kk, n);
    fill64(a);
    fill64(b);
    tensor<f64, 2> c = a.matmul(b);
    Stdio.printf("f64 %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, check64(c, a, b));
    }

i32 main(void)
    {
    gSeed = 777;
    String* st = Platform.env(String.withCString("XC_MM_STRICT"));
    gStrict = st.equals(String.withCString("fused")) ? 1 : st.equals(String.withCString("separate")) ? 2 : 0;
    plain32(1, 1, 1);
    plain32(63, 64, 65);
    plain32(65, 257, 129);
    plain32(257, 130, 63);
    views32(63, 65, 64);
    plain64(65, 129, 63);
    return 0;
    }
