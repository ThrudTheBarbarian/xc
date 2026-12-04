//xtc-flags: target=arm64 --par-style=auto
//xtc-na: xt6502, m68k, arm9, wasm32 — par runs on the native hosts
// par_auto_rows.xc — with --par-style=auto, a nest whose items each write a
// row of their own becomes a block (#16): item i writes K * i + j, j an
// inner counter below i (a triangle) or below a constant no wider than the
// row. A triangle's rows hold only while the run ends by item K + 1: past
// that, row i spills into row i + 1, and the run takes its items in order
// (guardhi=), as the loop is written. A nest reading the row before, an
// inner bound that runs past the row, and a constant bound wider than it
// stay loops.
#import "Stdio.xc"
#define N 600
f32 m[(N + 8) * N];
f32 v[N];
u32 c[N * 8 + 16];
f64 sum(u32 n)
    {
    f64 s = 0.0;
    for (u32 i in 0..n) : serial s = s + (f64)m[i] * (f64)(i % 7 + 1);
    return s;
    }
u64 csum(void)
    {
    u64 t = 0;
    for (u32 i in 0..N * 8 + 16) : serial t = t + (u64)c[i] * (u64)(i % 5 + 1);
    return t;
    }
void clear(void)
    {
    for (u32 i in 0..(N + 8) * N) : serial m[i] = 0.0;
    for (u32 i in 0..N * 8 + 16) : serial c[i] = 0;
    }
i32 main(void)
    {
    for (u32 i in 0..N) : serial v[i] = (f32)(i % 13) * 0.5;
    // A lower triangle: rows apart.
    clear();
    for (u32 i in 0..N)
        for (u32 j in 0..i)
            m[i * N + j] = v[i] * v[j] + (f32)(i - j);
    Stdio.printf("triangle %.1f\n", sum(N * N));
    // Rows of a constant width, a fixed column among them.
    for (u32 i in 0..N)
        {
        c[i * 8] = i;
        for (u32 j in 1..8)
            c[i * 8 + j] = i * j;
        }
    Stdio.printf("rows %lu\n", csum());
    // Past item K + 1 the rows spill: in order, as written.
    clear();
    for (u32 i in 0..N + 6)
        for (u32 j in 0..i)
            m[i * N + j] = (f32)(i * 3 + j);
    Stdio.printf("spill %.1f\n", sum((N + 8) * N));
    // Each row from the one before: a loop.
    clear();
    m[0] = 1.0;
    for (u32 i in 1..N)
        for (u32 j in 0..i)
            m[i * N + j] = m[(i - 1) * N + j] + 1.0;
    Stdio.printf("chain %.1f\n", sum(N * N));
    // An inner bound past the row: a loop.
    clear();
    for (u32 i in 0..N - 2)
        for (u32 j in 0..i + 2)
            m[i * N + j] = (f32)(i + j);
    Stdio.printf("past %.1f\n", sum(N * N));
    // A constant bound wider than the row: a loop.
    clear();
    for (u32 i in 0..N)
        for (u32 j in 0..9)
            c[i * 8 + j] = i + j;
    Stdio.printf("wide %lu\n", csum());
    return 0;
    }
