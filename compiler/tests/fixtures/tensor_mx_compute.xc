// tensor_mx_compute.xc — element-wise expressions with block-scaled (mx)
// tensors: operands of every format (mxfp8, mxfp8e5, mxfp4, mxint8 and an
// mx<f8, 16, axis: 0>), read whole blocks at a time, in f32 and f64
// expressions, broadcast and through views; and mx destinations, written a
// block at a time: new results, slice writes, compound assignments, a
// write that raises some blocks' scales and lowers others', an f4
// destination whose blocks do not start on a byte, an mx operand of its
// own destination. Every result is checked against a scalar reference
// written here: an mx element read is q[i, j] (T4d-1's exact read), the
// arithmetic is the expression's own in its element type, and an mx result
// is xc's rule applied to each block of the reference values (the scale
// 2^X the power of two at or above amax * (1 / max(E)) in f32, amax at
// least 1e-4 and X at most 127, each element the nearest value of the
// format to v / 2^X, a tie to the even pattern, saturating), compared as
// scale bytes and element values with their signs.
// Small tensors run on the calling thread, the 256 x 256 ones as par blocks
// (the CPU's threads or a GPU). The checks' own loops are `: serial`.
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"

u32 gSeed;
u32 gBad;

// The next of a fixed sequence of values, of magnitude about 2^k.
f32 next(i32 k)
    {
    gSeed = gSeed * 1103515245 + 12345;
    f64 v = ((f64)((gSeed >> 8) & 65535) / 65536.0 - 0.5) * 2.0;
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

// The format's non-negative finite values, ascending, by pattern: 0 f8
// (E4M3), 1 f8:pack(e5m2), 2 f4 (E2M1), 3 i8 (an integer times 2^-6).
f64 gVal[128];
u32 gCount;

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

// X for a block of values: the f32 product amax * (1 / max(E)), max(E) the
// table's largest value, then the power of two at or above it.
i32 scaleOf(f64* v, u64 n)
    {
    f32 amax = 0.0001;
    for (u64 q = 0; q < n; q++) : serial
        {
        f32 a = (f32)v[q];
        if (a < 0.0)
            a = -a;
        if (a > amax)
            amax = a;
        }
    f32 inv = (f32)(1.0 / gVal[gCount - 1]);
    f64 sf = (f64)(amax * inv);
    i32 x = -127;
    while (x < 127 && twoTo(x) < sf)
        x = x + 1;
    return x;
    }

// Is the element read `got` the reference element of v in a block with
// scale X: its value, and for zero its sign (a float format keeps -0)?
bool sameElement(f32 got, f64 v, i32 x, bool intFormat)
    {
    f64 s = v / twoTo(x);
    bool neg = s < 0.0 || (s == 0.0 && 1.0 / s < 0.0);
    if (neg)
        s = -s;
    f64 r = gVal[nearest(s)] * twoTo(x);
    if (neg)
        r = -r;
    if ((f64)got != r)
        return false;
    if (r == 0.0 && !intFormat)
        return (1.0 / (f64)got < 0.0) == neg;
    return true;
    }

// The reference blocks of `want` (r x c, row major) along dimension `axis`
// in blocks of B, up to `lim` along the axis, against the result's scale
// bytes (`sc`, blocks along the axis) and element reads (`got`).
void checkBlocksTo(tensor<f64, 2> want, tensor<f32, 2> got, tensor<u8, 2> sc, u64 axis, u64 B, u32 fmt, u64 lim)
    {
    table(fmt);
    f64 buf[32];
    u64 r = want.shape(0);
    u64 c = want.shape(1);
    u64 outer = axis == 1 ? r : c;
    u64 along = axis == 1 ? c : r;
    if (along > lim)
        along = lim;
    for (u64 o = 0; o < outer; o++) : serial
        for (u64 b0 = 0; b0 < along; b0 = b0 + B) : serial
            {
            u64 n = along - b0;
            if (n > B)
                n = B;
            for (u64 q = 0; q < n; q++) : serial
                buf[q] = axis == 1 ? want[o, b0 + q] : want[b0 + q, o];
            i32 x = scaleOf(&buf[0], n);
            u8 s = axis == 1 ? sc[o, b0 / B] : sc[b0 / B, o];
            if ((i32)s != x + 127)
                gBad = gBad + 1;
            for (u64 q = 0; q < n; q++) : serial
                {
                f32 g = axis == 1 ? got[o, b0 + q] : got[b0 + q, o];
                if (!sameElement(g, buf[q], x, fmt == 3))
                    gBad = gBad + 1;
                }
            }
    }

void checkBlocks(tensor<f64, 2> want, tensor<f32, 2> got, tensor<u8, 2> sc, u64 axis, u64 B, u32 fmt)
    {
    checkBlocksTo(want, got, sc, axis, B, fmt, want.shape(axis));
    }

// Element reads of each format's tensors, as f32.
tensor<f32, 2> reads8(tensor<mxfp8, 2> q)
    {
    tensor<f32, 2> g = new tensor<f32, 2>(q.shape(0), q.shape(1));
    for (u64 i = 0; i < q.shape(0); i++) : serial
        for (u64 j = 0; j < q.shape(1); j++) : serial
            g[i, j] = q[i, j];
    return g;
    }

tensor<f32, 2> reads5(tensor<mxfp8e5, 2> q)
    {
    tensor<f32, 2> g = new tensor<f32, 2>(q.shape(0), q.shape(1));
    for (u64 i = 0; i < q.shape(0); i++) : serial
        for (u64 j = 0; j < q.shape(1); j++) : serial
            g[i, j] = q[i, j];
    return g;
    }

tensor<f32, 2> reads4(tensor<mxfp4, 2> q)
    {
    tensor<f32, 2> g = new tensor<f32, 2>(q.shape(0), q.shape(1));
    for (u64 i = 0; i < q.shape(0); i++) : serial
        for (u64 j = 0; j < q.shape(1); j++) : serial
            g[i, j] = q[i, j];
    return g;
    }

tensor<f32, 2> readsI(tensor<mxint8, 2> q)
    {
    tensor<f32, 2> g = new tensor<f32, 2>(q.shape(0), q.shape(1));
    for (u64 i = 0; i < q.shape(0); i++) : serial
        for (u64 j = 0; j < q.shape(1); j++) : serial
            g[i, j] = q[i, j];
    return g;
    }

tensor<f32, 2> reads0(tensor<mx<f8, 16, axis: 0>, 2> q)
    {
    tensor<f32, 2> g = new tensor<f32, 2>(q.shape(0), q.shape(1));
    for (u64 i = 0; i < q.shape(0); i++) : serial
        for (u64 j = 0; j < q.shape(1); j++) : serial
            g[i, j] = q[i, j];
    return g;
    }

tensor<f32, 2> source(u64 r, u64 c)
    {
    tensor<f32, 2> a = new tensor<f32, 2>(r, c);
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            {
            // Each block about one magnitude, with some elements far smaller.
            i32 k = (i32)((i * 7 + j / 32 * 5) % 40) - 20;
            if (j % 5 == 3)
                k = k - 9;
            a[i, j] = next(k);
            }
    return a;
    }

void report(u8* what)
    {
    Stdio.printf("%s: %d mismatches\n", what, (i32)gBad);
    gBad = 0;
    }

// Every case at r x c.
void run(u64 r, u64 c, u8* what)
    {
    Stdio.printf("%s\n", what);
    tensor<f32, 2> a = source(r, c);
    tensor<f32, 2> b = source(r, c);
    tensor<f64, 2> bd = new tensor<f64, 2>(r, c);
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            bd[i, j] = (f64)b[i, j] * 1.000001;

    // Into each format: the cast.
    tensor<mxfp8, 2> q8 = (tensor<mxfp8, 2>)a;
    tensor<mxfp8e5, 2> q5 = (tensor<mxfp8e5, 2>)a;
    tensor<mxfp4, 2> q4 = (tensor<mxfp4, 2>)a;
    tensor<mxint8, 2> qi = (tensor<mxint8, 2>)a;
    tensor<mx<f8, 16, axis: 0>, 2> q0 = (tensor<mx<f8, 16, axis: 0>, 2>)a;
    tensor<f64, 2> want = new tensor<f64, 2>(r, c);
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            want[i, j] = (f64)a[i, j];
    checkBlocks(want, reads8(q8), q8.scales(), 1, 32, 0);
    checkBlocks(want, reads5(q5), q5.scales(), 1, 32, 1);
    checkBlocks(want, reads4(q4), q4.scales(), 1, 32, 2);
    checkBlocks(want, readsI(qi), qi.scales(), 1, 32, 3);
    checkBlocks(want, reads0(q0), q0.scales(), 0, 16, 0);
    report("casts in");

    // Operands of every format in one f32 expression, and out of mx.
    tensor<f32, 2> e = q8 * b + q5 - q4 * qi + q0;
    tensor<f32, 2> back = (tensor<f32, 2>)q4;
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            {
            f32 w = q8[i, j] * b[i, j] + q5[i, j] - q4[i, j] * qi[i, j] + q0[i, j];
            if (e[i, j] != w)
                gBad = gBad + 1;
            if (back[i, j] != q4[i, j])
                gBad = gBad + 1;
            }
    report("operands");

    // An f64 expression reads its mx operands in f64.
    tensor<f64, 2> e64 = q5 * bd - qi;
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            if (e64[i, j] != (f64)q5[i, j] * bd[i, j] - (f64)qi[i, j])
                gBad = gBad + 1;
    report("f64 operands");

    // Broadcast (a row against the axis-0 format, a column of scales) and
    // views: a slice along the unblocked dimension, a slice of whole
    // blocks, a transposed plain operand.
    tensor<f32, 1> row = new tensor<f32, 1>(c);
    for (u64 j = 0; j < c; j++) : serial
        row[j] = (f32)(j % 7) - 3.0;
    tensor<f32, 2> e2 = q0 * row;
    tensor<f32, 2> at = new tensor<f32, 2>(c, r);
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            at[j, i] = a[i, j];
    u64 h = r / 2;
    tensor<f32, 2> e3 = q8[h.., 32..] + at.transpose()[h.., 32..];
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            {
            if (e2[i, j] != q0[i, j] * row[j])
                gBad = gBad + 1;
            if (i >= h && j >= 32 && e3[i - h, j - 32] != q8[i, j] + a[i, j])
                gBad = gBad + 1;
            }
    report("broadcast and views");

    // New mx results of expressions, each block encoded from the
    // expression's values.
    tensor<mxfp4, 2> p4 = (tensor<mxfp4, 2>)(a * b - q8);
    tensor<mx<f8, 16, axis: 0>, 2> p0 = (tensor<mx<f8, 16, axis: 0>, 2>)(a + q5);
    tensor<mxint8, 2> pi = (tensor<mxint8, 2>)(q4 * bd);
    tensor<f64, 2> w4 = new tensor<f64, 2>(r, c);
    tensor<f64, 2> w0 = new tensor<f64, 2>(r, c);
    tensor<f64, 2> wi = new tensor<f64, 2>(r, c);
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            {
            w4[i, j] = (f64)(a[i, j] * b[i, j] - q8[i, j]);
            w0[i, j] = (f64)(a[i, j] + q5[i, j]);
            wi[i, j] = (f64)q4[i, j] * bd[i, j];
            }
    checkBlocks(w4, reads4(p4), p4.scales(), 1, 32, 2);
    checkBlocks(w0, reads0(p0), p0.scales(), 0, 16, 0);
    checkBlocks(wi, readsI(pi), pi.scales(), 1, 32, 3);
    report("mx results");

    // mx to mx, through f32.
    tensor<mxfp8, 2> m8 = (tensor<mxfp8, 2>)q4;
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            want[i, j] = (f64)q4[i, j];
    checkBlocks(want, reads8(m8), m8.scales(), 1, 32, 0);
    report("mx to mx");

    // Writes: a slice of whole blocks (the others keep theirs), large values
    // into the first blocks (their scales rise) and small ones into the
    // next (theirs fall), a compound assignment reading its own blocks, and
    // the destination read as an operand of its own write.
    tensor<f32, 2> old8 = reads8(q8);
    tensor<u8, 2> oldS = new tensor<u8, 2>(r, q8.scales().shape(1));
    for (u64 i = 0; i < r; i++) : serial
        for (u64 k = 0; k < oldS.shape(1); k++) : serial
            oldS[i, k] = q8.scales()[i, k];
    q8[.., 32..64] = b[.., 0..32] * 3.0;
    q8[.., 0..32] = a[.., 0..32] * 1000.0;
    q8[.., 64..96] = a[.., 64..96] * 0.001;
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            {
            if (j < 32)
                want[i, j] = (f64)(a[i, j] * 1000.0);
            else if (j < 64)
                want[i, j] = (f64)(b[i, j - 32] * 3.0);
            else if (j < 96)
                want[i, j] = (f64)(a[i, j] * 0.001);
            }
    checkBlocksTo(want, reads8(q8), q8.scales(), 1, 32, 0, 96);
    // The blocks from 96 on are as they were: scale bytes and elements.
    tensor<f32, 2> now8 = reads8(q8);
    for (u64 i = 0; i < r; i++) : serial
        {
        for (u64 k = 3; k < oldS.shape(1); k++) : serial
            if (q8.scales()[i, k] != oldS[i, k])
                gBad = gBad + 1;
        for (u64 j = 96; j < c; j++) : serial
            if (now8[i, j] != old8[i, j])
                gBad = gBad + 1;
        }
    report("slice writes");

    tensor<f32, 2> old4 = reads4(q4);
    q4 += b;
    tensor<f32, 2> oldi = readsI(qi);
    qi[.., ..] = qi * 0.5 + q8;
    tensor<f32, 2> old0 = reads0(q0);
    q0 *= 2.0;
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            {
            w4[i, j] = (f64)(old4[i, j] + b[i, j]);
            wi[i, j] = (f64)(oldi[i, j] * 0.5 + q8[i, j]);
            w0[i, j] = (f64)(old0[i, j] * 2.0);
            }
    checkBlocks(w4, reads4(q4), q4.scales(), 1, 32, 2);
    checkBlocks(wi, readsI(qi), qi.scales(), 1, 32, 3);
    checkBlocks(w0, reads0(q0), q0.scales(), 0, 16, 0);
    report("compound and self");

    // A fill: every element of a slice one value.
    q5[1.., ..] = 0.75;
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            want[i, j] = i >= 1 ? 0.75 : (f64)a[i, j];
    checkBlocks(want, reads5(q5), q5.scales(), 1, 32, 1);
    report("fill");
    }

// f4 in blocks of 2 along rows of odd length: the blocks of a row start on
// a byte only every other row, so the write runs on the calling thread.
void odd(u64 r, u64 c)
    {
    tensor<f32, 2> a = source(r, c);
    tensor<mx<f4, 2>, 2> q = (tensor<mx<f4, 2>, 2>)(a * 3.0);
    tensor<f64, 2> want = new tensor<f64, 2>(r, c);
    tensor<f32, 2> got = new tensor<f32, 2>(r, c);
    for (u64 i = 0; i < r; i++) : serial
        for (u64 j = 0; j < c; j++) : serial
            {
            want[i, j] = (f64)(a[i, j] * 3.0);
            got[i, j] = q[i, j];
            }
    checkBlocks(want, got, q.scales(), 1, 2, 2);
    report("f4 blocks off bytes");
    }

i32 main(void)
    {
    gSeed = 2026;
    run(4, 100, "small");
#if ARCH_m68k
    // The simulator's instruction budget: every kernel runs on the calling
    // thread there anyway.
    run(16, 96, "large");
    odd(5, 7);
    odd(15, 17);
#else
    run(256, 256, "large");
    odd(5, 7);
    odd(255, 257);
#endif
    return 0;
    }
