// tensor_mx_tile.xc — tile-scaled tensors, mx<E, R x C, scale: S>: one scale
// per R x C tile of the last two dimensions. Each cast is checked against a
// scalar reference written here from the quantiser's rule alone: amax, the
// tile's largest magnitude, at least 1e-4; the scale amax * (1 / max(E)) in
// f32, rounded to S (to nearest even for bf16 and f16, up to a power of two
// for e8m0); each element the nearest value of E to x / scale (a tie to the
// even pattern), saturating. An element reads as its value times the scale,
// one f32 multiply. The shapes leave short tiles at the bottom and the right
// edge. Then element reads, a write (which re-rounds its whole tile), views
// and copies, an expression, a 3-D tensor, and matrix products. The value
// tables come from counting each format's fields; the reference shares
// nothing with the compiler's routines.
//xtc-na: xt6502, m68k — a tensor value is wider than the 16 bytes xt6502 returns by value; on the ST the 260 x 300 cases reach the simulator's two billion instructions at fp8block32, after every earlier case matches 
#import "Stdio.xc"

u32 gSeed;
u32 gBad;

// The next of a fixed sequence of values, of magnitude about 2^k.
f32 next(i32 k)
    {
    gSeed = gSeed * 1103515245 + 12345;
    f64 r = (f64)((gSeed >> 8) & 65535) / 65536.0 - 0.5;
    f64 v = r * 2.0;
    while (k > 0)
        {
        v = v * 2.0;
        k = k - 1;
        }
    while (k < 0)
        {
        v = v / 2.0;
        k = k + 1;
        }
    return (f32)v;
    }

f64 twoTo(i32 e)
    {
    f64 p = 1.0;
    while (e > 0)
        {
        p = p * 2.0;
        e = e - 1;
        }
    while (e < 0)
        {
        p = p / 2.0;
        e = e + 1;
        }
    return p;
    }

// Each tile about one magnitude, with some elements far smaller.
tensor<f32, 2> source(u64 r, u64 c, u64 tr, u64 tc)
    {
    tensor<f32, 2> a = new tensor<f32, 2>(r, c);
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            {
            i32 k = (i32)((i / tr * 7 + j / tc * 5) % 50) - 30;
            if ((i + j) % 5 == 3)
                k = k - 9;
            a[i, j] = next(k);
            }
    return a;
    }

// The format's non-negative finite values, ascending, by pattern: 0 f8
// (E4M3), 1 f8:pack(e5m2), 2 f4 (E2M1), 3 i8 (an integer times 2^-6); its
// largest value's reciprocal in f32.
f64 gVal[128];
u32 gCount;
f32 gInv;

void table(u32 fmt)
    {
    gCount = 0;
    for (u32 p = 0; p < 128; p++) : serial
        {
        f64 v = 0.0;
        bool ok = true;
        if (fmt == 0)
            {
            u32 e = p >> 3;
            u32 m = p & 7;
            ok = p < 127;
            if (e == 0)
                v = (f64)m / 8.0 * twoTo(-6);
            else
                v = (1.0 + (f64)m / 8.0) * twoTo((i32)e - 7);
            }
        else if (fmt == 1)
            {
            u32 e = p >> 2;
            u32 m = p & 3;
            ok = p < 124;
            if (e == 0)
                v = (f64)m / 4.0 * twoTo(-14);
            else
                v = (1.0 + (f64)m / 4.0) * twoTo((i32)e - 15);
            }
        else if (fmt == 2)
            {
            u32 e = p >> 1;
            u32 m = p & 1;
            ok = p < 8;
            if (e == 0)
                v = (f64)m * 0.5;
            else
                v = (1.0 + (f64)m / 2.0) * twoTo((i32)e - 1);
            }
        else
            v = (f64)p / 64.0;
        if (ok)
            {
            gVal[gCount] = v;
            gCount = gCount + 1;
            }
        }
    gInv = (f32)(1.0 / gVal[gCount - 1]);
    }

// The pattern nearest s >= 0: a tie to the even pattern, saturating.
u32 nearest(f64 s)
    {
    u32 best = 0;
    for (u32 p = 1; p < gCount; p++) : serial
        {
        f64 d = s - gVal[p];
        if (d < 0.0)
            d = -d;
        f64 db = s - gVal[best];
        if (db < 0.0)
            db = -db;
        if (d < db || (d == db && (p & 1) == 0))
            best = p;
        }
    return best;
    }

// v > 0 rounded to nearest even with mb fraction bits, emin the smallest
// normal exponent (subnormals below it).
f64 roundTo(f64 v, i32 mb, i32 emin)
    {
    f64 a = v;
    i32 e = 0;
    while (a >= 2.0)
        {
        a = a / 2.0;
        e = e + 1;
        }
    while (a < 1.0)
        {
        a = a * 2.0;
        e = e - 1;
        }
    if (e < emin)
        e = emin;
    f64 ulp = twoTo(e - mb);
    f64 q = v / ulp;
    u64 k = (u64)q;
    f64 r = q - (f64)k;
    if (r > 0.5 || (r == 0.5 && (k & 1) != 0))
        k = k + 1;
    return (f64)k * ulp;
    }

// A tile's scale: S by code, 0 e8m0, 1 bf16, 2 f16, 3 f32.
f32 scaleOf(f32 amax, u32 sc)
    {
    f32 lim = 0.0001;
    f32 a = amax;
    if (a < lim)
        a = lim;
    f32 sf = a * gInv;
    if (sc == 0)
        {
        f64 p = twoTo(-127);
        while (p < (f64)sf)
            p = p * 2.0;
        return (f32)p;
        }
    if (sc == 1)
        return (f32)roundTo((f64)sf, 7, -126);
    if (sc == 2)
        return (f32)roundTo((f64)sf, 10, -14);
    return sf;
    }

// One tile of the source a (rows r0.., columns c0.., L0 x L1) against the
// cast's reads `back`, element values `el` (i8: the integers) and scales.
void checkTile(tensor<f32, 2> a, tensor<f32, 2> back, tensor<f32, 2> el, tensor<f32, 2> scales, u64 r0, u64 c0, u64 L0, u64 L1,
               u32 fmt, u32 sc, u64 ti, u64 tj)
    {
    f32 amax = 0.0;
    for (u64 i = r0; i < r0 + L0; i++) : serial
        for (u64 j = c0; j < c0 + L1; j++) : serial
            {
            f32 x = a[i, j];
            if (x < 0.0)
                x = -x;
            if (x > amax)
                amax = x;
            }
    f32 s = scaleOf(amax, sc);
    if (scales[ti, tj] != s)
        gBad = gBad + 1;
    for (u64 i = r0; i < r0 + L0; i++) : serial
        for (u64 j = c0; j < c0 + L1; j++) : serial
            {
            f32 q = a[i, j] / s;
            bool neg = q < 0.0;
            if (neg)
                q = -q;
            f64 ev = gVal[nearest((f64)q)];
            if (neg)
                ev = -ev;
            f64 got = (f64)el[i, j];
            if (fmt == 3)
                got = got / 64.0;
            if (got != ev)
                gBad = gBad + 1;
            if (back[i, j] != (f32)(ev * (f64)s))
                gBad = gBad + 1;
            }
    }

void checkAll(tensor<f32, 2> a, tensor<f32, 2> back, tensor<f32, 2> el, tensor<f32, 2> scales, u64 tr, u64 tc, u32 fmt, u32 sc)
    {
    u64 r = a.shape(0);
    u64 c = a.shape(1);
    for (u64 i = 0; i < r; i = i + tr) : serial
        for (u64 j = 0; j < c; j = j + tc) : serial
            {
            u64 L0 = r - i;
            if (L0 > tr)
                L0 = tr;
            u64 L1 = c - j;
            if (L1 > tc)
                L1 = tc;
            checkTile(a, back, el, scales, i, j, L0, L1, fmt, sc, i / tr, j / tc);
            }
    }

// e8m0 scale bytes as their values.
tensor<f32, 2> pow2(tensor<u8, 2> b)
    {
    tensor<f32, 2> s = new tensor<f32, 2>(b.shape(0), b.shape(1));
    for (u64 i = 0; i < b.shape(0); i++) : serial
        for (u64 j = 0; j < b.shape(1); j++) : serial
            s[i, j] = (f32)twoTo((i32)b[i, j] - 127);
    return s;
    }

void report(u8* what)
    {
    Stdio.printf("%s: %d mismatches\n", what, (i32)gBad);
    gBad = 0;
    }

// The reference product: k order from +0.0, each multiply and add rounded.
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

void same(tensor<f32, 2> x, tensor<f32, 2> y)
    {
    for (u64 i = 0; i < x.shape(0); i++) : serial
        for (u64 j = 0; j < x.shape(1); j++) : serial
            if (x[i, j] != y[i, j])
                gBad = gBad + 1;
    }

i32 main(void)
    {
    gSeed = 2026;
    tensor<f32, 2> a = source(10, 13, 4, 3);

    // The four scale types, f8 (E4M3) elements, 4 x 3 tiles on 10 x 13.
    table(0);
    tensor<mx<f8, 4 x 3>, 2> q0 = (tensor<mx<f8, 4 x 3>, 2>)a;
    tensor<f32, 2> b0 = (tensor<f32, 2>)q0;
    checkAll(a, b0, (tensor<f32, 2>)q0.elements(), pow2(q0.scales()), 4, 3, 0, 0);
    report("f8 4 x 3, e8m0 (the default)");
    tensor<mx<f8, 4 x 3, scale: bf16>, 2> q1 = (tensor<mx<f8, 4 x 3, scale: bf16>, 2>)a;
    tensor<f32, 2> b1 = (tensor<f32, 2>)q1;
    checkAll(a, b1, (tensor<f32, 2>)q1.elements(), (tensor<f32, 2>)q1.scales(), 4, 3, 0, 1);
    report("f8 4 x 3, bf16");
    tensor<mx<f8, 4 x 3, scale: f16>, 2> q2 = (tensor<mx<f8, 4 x 3, scale: f16>, 2>)a;
    tensor<f32, 2> b2 = (tensor<f32, 2>)q2;
    checkAll(a, b2, (tensor<f32, 2>)q2.elements(), (tensor<f32, 2>)q2.scales(), 4, 3, 0, 2);
    report("f8 4 x 3, f16");
    tensor<mx<f8, 4 x 3, scale: f32>, 2> q3 = (tensor<mx<f8, 4 x 3, scale: f32>, 2>)a;
    tensor<f32, 2> b3 = (tensor<f32, 2>)q3;
    checkAll(a, b3, (tensor<f32, 2>)q3.elements(), (tensor<f32, 2>)q3.scales(), 4, 3, 0, 3);
    report("f8 4 x 3, f32");

    // The other element formats.
    tensor<f32, 2> a5 = source(11, 7, 5, 2);
    table(1);
    tensor<mx<f8:pack(e5m2), 5 x 2, scale: bf16>, 2> q5 = (tensor<mx<f8:pack(e5m2), 5 x 2, scale: bf16>, 2>)a5;
    checkAll(a5, (tensor<f32, 2>)q5, (tensor<f32, 2>)q5.elements(), (tensor<f32, 2>)q5.scales(), 5, 2, 1, 1);
    report("f8:pack(e5m2) 5 x 2, bf16");
    tensor<f32, 2> a4 = source(8, 10, 3, 4);
    table(2);
    tensor<mx<f4, 3 x 4, scale: f32>, 2> q4 = (tensor<mx<f4, 3 x 4, scale: f32>, 2>)a4;
    checkAll(a4, (tensor<f32, 2>)q4, (tensor<f32, 2>)q4.elements(), (tensor<f32, 2>)q4.scales(), 3, 4, 2, 3);
    report("f4 3 x 4, f32");
    tensor<mx<f4, 3 x 3, scale: ue8m0>, 2> q4e = (tensor<mx<f4, 3 x 3, scale: ue8m0>, 2>)a4;
    checkAll(a4, (tensor<f32, 2>)q4e, (tensor<f32, 2>)q4e.elements(), pow2(q4e.scales()), 3, 3, 2, 0);
    report("f4 3 x 3, ue8m0");
    tensor<f32, 2> ai = source(5, 17, 2, 8);
    table(3);
    tensor<mx<i8, 2 x 8, scale: f16>, 2> qi = (tensor<mx<i8, 2 x 8, scale: f16>, 2>)ai;
    checkAll(ai, (tensor<f32, 2>)qi, (tensor<f32, 2>)qi.elements(), (tensor<f32, 2>)qi.scales(), 2, 8, 3, 2);
    report("i8 2 x 8, f16");

    // Large enough for the par runtime (the CPU's threads or a GPU): the
    // checkpoints' formats, 128 x 128 tiles, short ones at both edges.
    table(0);
    tensor<f32, 2> big = source(260, 300, 128, 128);
    tensor<fp8block, 2> fb = (tensor<fp8block, 2>)big;
    tensor<f32, 2> fbb = (tensor<f32, 2>)fb;
    checkAll(big, fbb, (tensor<f32, 2>)fb.elements(), (tensor<f32, 2>)fb.scales(), 128, 128, 0, 1);
    report("fp8block 260 x 300");
    tensor<fp8block32, 2> fb32 = (tensor<fp8block32, 2>)big;
    checkAll(big, (tensor<f32, 2>)fb32, (tensor<f32, 2>)fb32.elements(), (tensor<f32, 2>)fb32.scales(), 128, 128, 0, 3);
    report("fp8block32 260 x 300");
    tensor<mx<f8, 32 x 32>, 2> f32x = (tensor<mx<f8, 32 x 32>, 2>)big;
    checkAll(big, (tensor<f32, 2>)f32x, (tensor<f32, 2>)f32x.elements(), pow2(f32x.scales()), 32, 32, 0, 0);
    report("mx<f8, 32 x 32> 260 x 300");
    tensor<bf16, 2> fs = fb.scales();
    Stdio.printf("fp8block scales %d x %d, elements %d x %d\n", (i32)fs.shape(0), (i32)fs.shape(1), (i32)fb.elements().shape(0),
                 (i32)fb.elements().shape(1));

    // Element reads give what the conversion gives; f64 the same values.
    tensor<f64, 2> d1 = (tensor<f64, 2>)q1;
    for (u64 i = 0; i < 10; i++) : serial
        for (u64 j = 0; j < 13; j++) : serial
            {
            if (q1[i, j] != b1[i, j] || d1[i, j] != (f64)b1[i, j] || q0[i, j] != b0[i, j])
                gBad = gBad + 1;
            }
    report("reads");

    // A write re-rounds its tile: raise the tile's largest value, then
    // lower it to 0; each time the tile is the quantised edited tile, and
    // every other tile is as it was.
    for (u32 pass = 0; pass < 2; pass++) : serial
        {
        tensor<f32, 2> before = (tensor<f32, 2>)q2;
        tensor<f32, 2> sbefore = (tensor<f32, 2>)q2.scales();
        f32 v = 3000.0;
        if (pass == 1)
            v = 0.0;
        q2[5, 4] = v;
        tensor<f32, 2> edited = before.copy();
        edited[5, 4] = v;
        tensor<f32, 2> after = (tensor<f32, 2>)q2;
        tensor<f32, 2> safter = (tensor<f32, 2>)q2.scales();
        tensor<f32, 2> el = (tensor<f32, 2>)q2.elements();
        checkTile(edited, after, el, safter, 4, 3, 4, 3, 0, 2, 1, 1);
        for (u64 i = 0; i < 10; i++) : serial
            for (u64 j = 0; j < 13; j++) : serial
                if ((i < 4 || i >= 8 || j < 3 || j >= 6) && after[i, j] != before[i, j])
                    gBad = gBad + 1;
        for (u64 i = 0; i < 3; i++) : serial
            for (u64 j = 0; j < 5; j++) : serial
                if ((i != 1 || j != 1) && safter[i, j] != sbefore[i, j])
                    gBad = gBad + 1;
        if (pass == 0 && !(safter[1, 1] > sbefore[1, 1]))
            gBad = gBad + 1;
        if (pass == 1 && !(safter[1, 1] < sbefore[1, 1]))
            gBad = gBad + 1;
        }
    report("writes");

    // Views: a slice on tile boundaries shares the storage (a write through
    // it shows in q3); one off them is a copy into new tiles, quantised from
    // the slice's values.
    u64 r0 = 4;
    u64 r1 = 10;
    u64 c0 = 3;
    u64 c1 = 9;
    tensor<mx<f8, 4 x 3, scale: f32>, 2> v = q3[r0..r1, c0..c1];
    tensor<f32, 2> vs = (tensor<f32, 2>)v.scales();
    tensor<f32, 2> qs = (tensor<f32, 2>)q3.scales();
    if (v.shape(0) != 6 || v.shape(1) != 6 || vs.shape(0) != 2 || vs.shape(1) != 2 || vs[0, 0] != qs[1, 1] || vs[1, 1] != qs[2, 2])
        gBad = gBad + 1;
    v[0, 0] = 1.5;
    if (q3[4, 3] != v[0, 0] || q3[5, 4] != v[1, 1])
        gBad = gBad + 1;
    r0 = 1;
    c0 = 2;
    tensor<mx<f8, 4 x 3, scale: f32>, 2> cpy = q3[r0..r1, c0..c1];
    tensor<f32, 2> src = (tensor<f32, 2>)q3;
    tensor<f32, 2> part = new tensor<f32, 2>(9, 7);
    for (u64 i = 0; i < 9; i++) : serial
        for (u64 j = 0; j < 7; j++) : serial
            part[i, j] = src[i + 1, j + 2];
    checkAll(part, (tensor<f32, 2>)cpy, (tensor<f32, 2>)cpy.elements(), (tensor<f32, 2>)cpy.scales(), 4, 3, 0, 3);
    cpy[0, 0] = 99.0;
    if (q3[1, 2] == 99.0)
        gBad = gBad + 1;
    // copy() keeps the patterns and scales as they are.
    tensor<mx<f8, 4 x 3, scale: f32>, 2> whole = q3.copy();
    same((tensor<f32, 2>)whole, (tensor<f32, 2>)q3);
    same((tensor<f32, 2>)whole.scales(), (tensor<f32, 2>)q3.scales());
    report("views");

    // An expression reads a tile-scaled operand as its values; one written
    // into a tile-scaled destination quantises each tile.
    tensor<f32, 2> e = q1 * 2.0 + a;
    tensor<f32, 2> ew = new tensor<f32, 2>(10, 13);
    for (u64 i = 0; i < 10; i++) : serial
        for (u64 j = 0; j < 13; j++) : serial
            ew[i, j] = b1[i, j] * 2.0 + a[i, j];
    same(e, ew);
    tensor<mx<f8, 4 x 3, scale: bf16>, 2> qe = new tensor<mx<f8, 4 x 3, scale: bf16>, 2>(10, 13);
    qe[.., ..] = a * 0.5;
    tensor<f32, 2> ah = a * 0.5;
    checkAll(ah, (tensor<f32, 2>)qe, (tensor<f32, 2>)qe.elements(), (tensor<f32, 2>)qe.scales(), 4, 3, 0, 1);
    report("expressions");

    // A 3-D tensor: one scale grid per leading index.
    tensor<f32, 3> a3 = new tensor<f32, 3>(2, 9, 7);
    for (u64 k = 0; k < 2; k++) : serial
        for (u64 i = 0; i < 9; i++) : serial
            for (u64 j = 0; j < 7; j++) : serial
                a3[k, i, j] = next((i32)(k * 3 + i / 4) - 4);
    tensor<mx<f8, 4 x 4, scale: bf16>, 3> q33 = (tensor<mx<f8, 4 x 4, scale: bf16>, 3>)a3;
    tensor<f32, 3> b33 = (tensor<f32, 3>)q33;
    tensor<f32, 3> e33 = (tensor<f32, 3>)q33.elements();
    tensor<f32, 3> s33 = (tensor<f32, 3>)q33.scales();
    for (u64 k = 0; k < 2; k++) : serial
        checkAll(a3[k, .., ..], b33[k, .., ..], e33[k, .., ..], s33[k, .., ..], 4, 4, 0, 1);
    Stdio.printf("3-D scales %d x %d x %d\n", (i32)s33.shape(0), (i32)s33.shape(1), (i32)s33.shape(2));
    report("3-D");

    // Products: a tile-scaled operand multiplies as its values, small (the
    // calling thread) and large (the par runtime's tiles), on either side.
    tensor<f32, 2> bm = source(13, 5, 4, 4);
    same(q1.matmul(bm), product(b1, bm));
    tensor<f32, 2> rhs = source(300, 90, 128, 128);
    same(fb.matmul(rhs), product(fbb, rhs));
    tensor<f32, 2> lhs = source(70, 260, 128, 128);
    tensor<mx<f8, 128 x 128, scale: f16>, 2> qr = (tensor<mx<f8, 128 x 128, scale: f16>, 2>)big;
    same(lhs.matmul(qr), product(lhs, (tensor<f32, 2>)qr));
    report("matmul");

    Stdio.printf("q1[1, 5] %e fb[200, 250] %e qi[3, 9] %e\n", (f64)q1[1, 5], (f64)fb[200, 250], (f64)qi[3, 9]);
    return 0;
    }
