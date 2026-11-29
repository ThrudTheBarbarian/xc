// tensor_mx_roundtrip.xc — block-scaled tensors (mxfp8, mxfp8e5, mxfp4,
// mxint8, and an mx<f8, 16, axis: 0>) made by the tensor cast from f32 and
// read back, every element and scale checked against a scalar reference
// written here from the OCP MX rule alone: the scale 2^X with X =
// floor(log2(amax)) - emax kept to -127..127, each element the nearest value
// of the element format to v / 2^X (a tie to the even pattern), saturating.
// The values span many binades, so blocks get many scales and their small
// elements land on subnormals and zero; the rows are 70 long, so the last
// block of each is short. The reference builds each format's value table by
// counting its fields; it shares nothing with the compiler's routines.
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"

u32 gSeed;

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

// The format's non-negative finite values, ascending, by pattern: 0 f8
// (E4M3), 1 f8:pack(e5m2), 2 f4 (E2M1), 3 i8 (an integer times 2^-6).
f64 gVal[128];
u32 gCount;
i32 gEmax;

void table(u32 fmt)
    {
    gCount = 0;
    for (u32 p = 0; p < 128; p++)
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
    gEmax = 8;
    if (fmt == 1)
        gEmax = 15;
    else if (fmt == 2)
        gEmax = 2;
    else if (fmt == 3)
        gEmax = 0;
    }

// The pattern nearest s >= 0: a tie to the even pattern, saturating.
u32 nearest(f64 s)
    {
    u32 best = 0;
    for (u32 p = 1; p < gCount; p++)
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

// X for a block of values.
i32 scaleOf(f64* v, u32 n)
    {
    f64 amax = 0.0;
    for (u32 q = 0; q < n; q++)
        {
        f64 a = v[q];
        if (a < 0.0)
            a = -a;
        if (a > amax)
            amax = a;
        }
    if (amax == 0.0)
        return -127;
    i32 e = 0;
    while (amax >= 2.0)
        {
        amax = amax / 2.0;
        e = e + 1;
        }
    while (amax < 1.0)
        {
        amax = amax * 2.0;
        e = e - 1;
        }
    i32 x = e - gEmax;
    if (x < -127)
        x = -127;
    if (x > 127)
        x = 127;
    return x;
    }

// The reference value of v in a block with scale X.
f64 refValue(f64 v, i32 x)
    {
    f64 s = v / twoTo(x);
    bool neg = s < 0.0;
    if (neg)
        s = -s;
    f64 r = gVal[nearest(s)] * twoTo(x);
    if (neg)
        return -r;
    return r;
    }

u32 gBad;

// One row of a source against its round trip: the scales and every value.
void checkRow(tensor<f32, 2> a, tensor<f32, 2> back, tensor<u8, 2> scales, u64 i, u64 B)
    {
    f64 buf[32];
    u64 n = a.shape(1);
    for (u64 j0 = 0; j0 < n; j0 = j0 + B)
        {
        u64 m = n - j0;
        if (m > B)
            m = B;
        for (u64 q = 0; q < m; q++)
            buf[q] = (f64)a[i, j0 + q];
        i32 x = scaleOf(&buf[0], (u32)m);
        if ((i32)scales[i, j0 / B] != x + 127)
            gBad = gBad + 1;
        for (u64 q = 0; q < m; q++)
            if ((f64)back[i, j0 + q] != refValue(buf[q], x))
                gBad = gBad + 1;
        }
    }

tensor<f32, 2> source(u64 r, u64 c)
    {
    tensor<f32, 2> a = new tensor<f32, 2>(r, c);
    for (u64 i = 0; i < r; i++)
        for (u64 j = 0; j < c; j++)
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

i32 main(void)
    {
    gSeed = 2026;
    tensor<f32, 2> a = source(4, 70);

    table(0);
    tensor<mxfp8, 2> q8 = (tensor<mxfp8, 2>)a;
    tensor<f32, 2> b8 = (tensor<f32, 2>)q8;
    for (u64 i = 0; i < 4; i++)
        checkRow(a, b8, q8.scales(), i, 32);
    report("mxfp8");

    table(1);
    tensor<mxfp8e5, 2> q5 = (tensor<mxfp8e5, 2>)a;
    tensor<f32, 2> b5 = (tensor<f32, 2>)q5;
    for (u64 i = 0; i < 4; i++)
        checkRow(a, b5, q5.scales(), i, 32);
    report("mxfp8e5");

    table(2);
    tensor<mxfp4, 2> q4 = (tensor<mxfp4, 2>)a;
    tensor<f32, 2> b4 = (tensor<f32, 2>)q4;
    for (u64 i = 0; i < 4; i++)
        checkRow(a, b4, q4.scales(), i, 32);
    report("mxfp4");

    table(3);
    tensor<mxint8, 2> qi = (tensor<mxint8, 2>)a;
    tensor<f32, 2> bi = (tensor<f32, 2>)qi;
    for (u64 i = 0; i < 4; i++)
        checkRow(a, bi, qi.scales(), i, 32);
    report("mxint8");

    // The elements themselves: mxfp4's elements() hold the patterns' values
    // and mxint8's the integers.
    tensor<f4, 2> e4 = q4.elements();
    tensor<i8, 2> ei = qi.elements();
    tensor<u8, 2> s4 = q4.scales();
    tensor<u8, 2> si = qi.scales();
    for (u64 i = 0; i < 4; i++)
        for (u64 j = 0; j < 70; j++)
            {
            if ((f64)e4[i, j] * twoTo((i32)s4[i, j / 32] - 127) != (f64)b4[i, j])
                gBad = gBad + 1;
            if ((f64)ei[i, j] / 64.0 * twoTo((i32)si[i, j / 32] - 127) != (f64)bi[i, j])
                gBad = gBad + 1;
            }
    report("elements");

    // Blocks of 16 down the first dimension: transpose the source, so each
    // column of the 70 x 4 tensor is a row of a above.
    table(0);
    tensor<f32, 2> at = new tensor<f32, 2>(70, 4);
    for (u64 i = 0; i < 70; i++)
        for (u64 j = 0; j < 4; j++)
            at[i, j] = a[j, i];
    tensor<mx<f8, 16, axis: 0>, 2> qc = (tensor<mx<f8, 16, axis: 0>, 2>)at;
    tensor<f32, 2> bc = (tensor<f32, 2>)qc;
    tensor<u8, 2> sc = qc.scales();
    Stdio.printf("axis 0 scales: %d x %d\n", (i32)sc.shape(0), (i32)sc.shape(1));
    tensor<f32, 2> back = new tensor<f32, 2>(4, 70);
    tensor<u8, 2> sct = new tensor<u8, 2>(4, 5);
    for (u64 i = 0; i < 70; i++)
        for (u64 j = 0; j < 4; j++)
            back[j, i] = bc[i, j];
    for (u64 i = 0; i < 5; i++)
        for (u64 j = 0; j < 4; j++)
            sct[j, i] = sc[i, j];
    for (u64 i = 0; i < 4; i++)
        checkRow(a, back, sct, i, 16);
    report("mx<f8, 16, axis: 0>");

    // Back to the source's own types: f64 holds every value exactly too.
    tensor<f64, 2> d4 = (tensor<f64, 2>)q4;
    for (u64 i = 0; i < 4; i++)
        for (u64 j = 0; j < 70; j++)
            if (d4[i, j] != (f64)b4[i, j])
                gBad = gBad + 1;
    report("f64");
    Stdio.printf("q4[1, 5] %f q8[2, 40] %f\n", (f64)q4[1, 5], (f64)q8[2, 40]);
    return 0;
    }
