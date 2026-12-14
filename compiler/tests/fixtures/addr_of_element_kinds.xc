//xtc-flags: target=arm64
// `&a[i]` is the address of element i of the array `a` is or refers to,
// for every array kind and element type (#1557). `T[]` before a name, and
// `T name[]` after it, is a reference to an array (a pointer), as `f4[]` and
// a parameter's `T name[]` are, unless an initialiser sizes the array
// (`u8[] lit = { … }`). `i16[] a = new i16[n]` used to keep a zero-element
// array in the frame: the heap pointer was stored into it as 32 bits, every
// `a[i]` indexed the frame, and `&a[0]` was the variable's own slot.
// `ln` has 60000 elements, so its `.length` fits m68k's 16-bit count.
#import "Stdio.xc"

struct S { i32 a; i16 b; };

class Box
    {
    i16[] p;
    i16 q[];
    i16 f[8];
    }

i16 gfix[16];
i16[] gref;
i16 gpost[];

void fill16(i16* a, i32 n, i16 v)
{
    for (i32 i = 0; i < n; i++) : serial
        a[i] = (i16)(v + (i16)i);
}
void fill8(u8* a, i32 n, u8 v)
{
    for (i32 i = 0; i < n; i++) : serial
        a[i] = v;
}
void fill32(u32* a, i32 n, u32 v)
{
    for (i32 i = 0; i < n; i++) : serial
        a[i] = v;
}
void fill64(i64* a, i32 n, i64 v)
{
    for (i32 i = 0; i < n; i++) : serial
        a[i] = v;
}
void fillf(f32* a, i32 n, f32 v)
{
    for (i32 i = 0; i < n; i++) : serial
        a[i] = v;
}
void filld(f64* a, i32 n, f64 v)
{
    for (i32 i = 0; i < n; i++) : serial
        a[i] = v;
}
i32 sumPre(i16[] a, i32 n)
{
    i32 s = 0;
    for (i32 i = 0; i < n; i++) : serial
        s += (i32)a[i];
    return s;
}
i32 sumPost(i16 a[], i32 n)
{
    i32 s = 0;
    for (i32 i = 0; i < n; i++) : serial
        s += (i32)a[i];
    return s;
}
i16[] make16(u32 n)
{
    return new i16[n];
}

i32 main(void)
{
    // Locals: fixed, `T[]` with new, `T name[]` with new.
    i16 lf[16];
    fill16(&lf[0], 16, 1);
    fill16(&lf[8], 8, 100);
    Stdio.printf("lf %d %d %d %d\n", (i32)lf[0], (i32)lf[7], (i32)lf[8], (i32)lf[15]);
    i16[] ln = new i16[60000];
    fill16(&ln[0], 60000, 23);
    fill16(&ln[5], 3, -7);
    Stdio.printf("ln %d %d %d %d %d %d len %u\n", (i32)ln[0], (i32)ln[4], (i32)ln[5], (i32)ln[7], (i32)ln[8], (i32)ln[59999], ln.length);
    i16 lp[] = new i16[50];
    fill16(&lp[0], 50, 0);
    fill16(&lp[10], 5, 3);
    Stdio.printf("lp %d %d %d %d len %u\n", (i32)lp[9], (i32)lp[10], (i32)lp[14], (i32)lp[15], lp.length);

    // Other element types.
    u8[] b = new u8[300];
    fill8(&b[0], 300, 9);
    fill8(&b[299], 1, 200);
    u32[] w = new u32[40];
    fill32(&w[0], 40, 7);
    fill32(&w[39], 1, 4000000000);
    i64[] q = new i64[6];
    fill64(&q[0], 6, -1);
    fill64(&q[2], 1, 5000000000);
    f32[] f = new f32[10];
    fillf(&f[0], 10, 0.25);
    fillf(&f[3], 2, 1.5);
    f64 d[] = new f64[10];
    filld(&d[0], 10, -2.0);
    filld(&d[9], 1, 3.125);
    Stdio.printf("types %u %u %u %u %ld %ld %g %g %g %g\n", (u32)b[0], (u32)b[299], w[0], w[39], q[1], q[2], (f64)f[2], (f64)f[4], d[0], d[9]);
    S[] s = new S[4];
    S* sp = &s[2];
    sp.a = 5;
    sp.b = 6;
    Stdio.printf("struct %d %d %d\n", s[2].a, (i32)s[2].b, s[1].a);

    // Fields: `T[]`, `T name[]`, fixed.
    Box* bx = new Box();
    bx.p = new i16[10];
    bx.q = make16(12);
    fill16(&bx.p[0], 10, 1);
    fill16(&bx.q[3], 2, 40);
    fill16(&bx.f[2], 2, 60);
    Stdio.printf("box %d %d %d %d %d\n", (i32)bx.p[9], (i32)bx.q[3], (i32)bx.q[4], (i32)bx.f[2], (i32)bx.f[3]);

    // Globals: fixed, `T[]`, `T name[]`.
    gref = make16(20);
    gpost = make16(8);
    fill16(&gref[0], 20, 0);
    fill16(&gref[19], 1, 77);
    fill16(&gfix[0], 16, 10);
    fill16(&gpost[7], 1, 88);
    Stdio.printf("globals %d %d %d %d\n", (i32)gref[18], (i32)gref[19], (i32)gfix[15], (i32)gpost[7]);

    // Parameters, both spellings, from every kind.
    Stdio.printf("params %d %d %d %d\n", sumPre(&ln[5], 3), sumPost(&lf[8], 2), sumPre(bx.p, 3), sumPost(gref, 20));

    // A brace list still sizes a `T[]` array, in the frame.
    u8[] lit = { 1, 2, 3 };
    fill8(&lit[1], 1, 50);
    Stdio.printf("lit %u %u %u\n", (u32)lit[0], (u32)lit[1], (u32)lit[2]);
    delete ln;
    return 0;
    }
