// par_tensor_matmul — tensor<T, 2>.matmul: `a.matmul(b)` makes the product,
// `c.matmul(a, b)` writes it into c. Every element is checked bit for bit
// against the sum in k order from +0.0, a multiply and an add each rounded,
// read through the tensors' own indexing. Sizes cover one element, the tile
// edges (63, 64, 65, 257), no k at all, no rows, non-square shapes; views
// with an offset and a row stride wider than the matrix, transposed
// operands, a broadcast row, a transposed destination, a destination over an
// operand's storage, and f64. Products under 32768 multiply-adds run on the
// calling thread; the others are par blocks, wherever par runs them.
//xtc-na: xt6502 — tensors are not available there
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

bool same32(f32 x, f32 y)
    {
    return *(u32*)&x == *(u32*)&y;
    }

bool same64(f64 x, f64 y)
    {
    return *(u64*)&x == *(u64*)&y;
    }

// The elements of c that are not a's rows by b's columns, summed in k order.
u32 check32(tensor<f32, 2> c, tensor<f32, 2> a, tensor<f32, 2> b)
    {
    u32 bad = 0;
    if (c.shape(0) != a.shape(0) || c.shape(1) != b.shape(1))
        return 1000000;
    for (u64 i = 0; i < c.shape(0); i++) : serial
        for (u64 j = 0; j < c.shape(1); j++) : serial
            {
            f32 s = 0.0;
            for (u64 k = 0; k < a.shape(1); k++) :goal(accuracy)
                {
                f32 p = a[i, k] * b[k, j];
                s = s + p;
                }
            if (!same32(s, c[i, j]))
                bad++;
            }
    return bad;
    }

u32 check64(tensor<f64, 2> c, tensor<f64, 2> a, tensor<f64, 2> b)
    {
    u32 bad = 0;
    if (c.shape(0) != a.shape(0) || c.shape(1) != b.shape(1))
        return 1000000;
    for (u64 i = 0; i < c.shape(0); i++) : serial
        for (u64 j = 0; j < c.shape(1); j++) : serial
            {
            f64 s = 0.0d;
            for (u64 k = 0; k < a.shape(1); k++) :goal(accuracy)
                {
                f64 p = a[i, k] * b[k, j];
                s = s + p;
                }
            if (!same64(s, c[i, j]))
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

void plain64(u64 m, u64 n, u64 kk)
    {
    tensor<f64, 2> a = new tensor<f64, 2>(m, kk);
    tensor<f64, 2> b = new tensor<f64, 2>(kk, n);
    fill64(a);
    fill64(b);
    tensor<f64, 2> c = a.matmul(b);
    Stdio.printf("f64 %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, check64(c, a, b));
    }

// A from row 3, column 2 of a wider tensor; B the transpose of a slice of
// another (its k stride 1, its column stride a row of that one); C written
// in place into a slice of a third, whose other elements must keep 7.0.
void views32(u64 m, u64 n, u64 kk)
    {
    tensor<f32, 2> wa = new tensor<f32, 2>(m + 5, kk + 9);
    fill32(wa);
    tensor<f32, 2> a = wa[3..3 + m, 2..2 + kk];
    tensor<f32, 2> wb = new tensor<f32, 2>(n + 2, kk + 7);
    fill32(wb);
    tensor<f32, 2> b = wb[1..1 + n, 4..4 + kk].transpose();
    tensor<f32, 2> wc = new tensor<f32, 2>(m + 4, 2 * n + 3);
    for (u64 i = 0; i < wc.shape(0); i++) : serial
        for (u64 j = 0; j < wc.shape(1); j++) : serial
            wc[i, j] = 7.0;
    tensor<f32, 2> c = wc[2..2 + m, 3..3 + n];
    c.matmul(a, b);
    u32 bad = check32(c, a, b);
    for (u64 i = 0; i < wc.shape(0); i++) : serial
        for (u64 j = 0; j < wc.shape(1); j++) : serial
            if ((i < 2 || i >= 2 + m || j < 3 || j >= 3 + n) && wc[i, j] != 7.0)
                bad++;
    Stdio.printf("f32 view %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, bad);
    }

// A transposed (its row stride 1), and the product written into a
// transposed destination (its column stride a row of the storage).
void transposed32(u64 m, u64 n, u64 kk)
    {
    tensor<f32, 2> at = new tensor<f32, 2>(kk, m);
    tensor<f32, 2> b = new tensor<f32, 2>(kk, n);
    fill32(at);
    fill32(b);
    tensor<f32, 2> a = at.transpose();
    tensor<f32, 2> ct = new tensor<f32, 2>(n, m);
    tensor<f32, 2> c = ct.transpose();
    c.matmul(a, b);
    Stdio.printf("f32 transposed %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, check32(c, a, b));
    }

// One row of A repeated down every row (stride 0), by B.
void broadcast32(u64 m, u64 n, u64 kk)
    {
    tensor<f32, 2> r = new tensor<f32, 2>(1, kk);
    tensor<f32, 2> b = new tensor<f32, 2>(kk, n);
    fill32(r);
    fill32(b);
    tensor<f32, 2> a = r.broadcast(m, kk);
    tensor<f32, 2> c = a.matmul(b);
    Stdio.printf("f32 broadcast %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, check32(c, a, b));
    }

// s = s * t, written over its own operand: the product of the values s held.
void alias32(u64 n)
    {
    tensor<f32, 2> s = new tensor<f32, 2>(n, n);
    tensor<f32, 2> t = new tensor<f32, 2>(n, n);
    fill32(s);
    fill32(t);
    tensor<f32, 2> before = s.copy();
    s.matmul(s, t);
    Stdio.printf("f32 alias %ux%ux%u: %u differ\n", (u32)n, (u32)n, (u32)n, check32(s, before, t));
    }

// No k: every element is +0.0. No rows: an empty result.
void empty32(void)
    {
    tensor<f32, 2> a = new tensor<f32, 2>(3, 0);
    tensor<f32, 2> b = new tensor<f32, 2>(0, 4);
    tensor<f32, 2> c = a.matmul(b);
    u32 bad = 0;
    for (u64 i = 0; i < 3; i++) : serial
        for (u64 j = 0; j < 4; j++) : serial
            if (!same32(c[i, j], 0.0))
                bad++;
    tensor<f32, 2> e = new tensor<f32, 2>(0, 5);
    tensor<f32, 2> f = new tensor<f32, 2>(5, 6);
    tensor<f32, 2> g = e.matmul(f);
    Stdio.printf("f32 3x4x0: %u differ, 0x6x5: %ux%u\n", bad, (u32)g.shape(0), (u32)g.shape(1));
    }

void views64(u64 m, u64 n, u64 kk)
    {
    tensor<f64, 2> at = new tensor<f64, 2>(kk + 3, m + 1);
    fill64(at);
    tensor<f64, 2> a = at[2..2 + kk, 1..1 + m].transpose();
    tensor<f64, 2> b = new tensor<f64, 2>(kk, n);
    fill64(b);
    tensor<f64, 2> wc = new tensor<f64, 2>(m + 1, n + 5);
    tensor<f64, 2> c = wc[1..1 + m, 5..5 + n];
    c.matmul(a, b);
    Stdio.printf("f64 view %ux%ux%u: %u differ\n", (u32)m, (u32)n, (u32)kk, check64(c, a, b));
    }

i32 main(void)
    {
    gSeed = 4242;
    plain32(1, 1, 1);
    plain32(63, 64, 65);
    plain32(64, 64, 64);
    plain32(65, 63, 1);
    plain32(257, 130, 63);
    plain32(7, 257, 129);
    views32(65, 129, 63);
    views32(5, 3, 7);
    transposed32(63, 65, 64);
    broadcast32(64, 65, 66);
    alias32(64);
    empty32();
    plain64(1, 1, 1);
    plain64(65, 129, 63);
    views64(63, 65, 64);
    return 0;
    }
