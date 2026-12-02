// tensor_mx_edge.xc — the edge cases of block-scaled storage, as patterns
// and scale bytes. A NaN is an element NaN in f8 and f8:pack(e5m2) and makes
// the whole block NaN (scale 255) in f4 and i8, which hold no NaN; an
// infinity is an infinity in f8:pack(e5m2), NaN in f8, and makes the block
// NaN in f4 and i8. The scale is the power of two at or above amax / max(E),
// so a block whose largest element is beyond max(E) takes the next scale up
// and keeps that element instead of clipping it. Small elements round to the
// subnormals, a tie to the even pattern. amax is taken as at least 1e-4: an
// all-zero block takes the scale of 1e-4 and keeps the sign of a zero, and a
// block far below it rounds to zero. An f64 source above f32's range
// saturates at scale 254, which reads back exactly in f64 and as infinity in
// f32. A new tensor is zero with scale 0.
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"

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

// A block's first values: 0 elsewhere.
tensor<f64, 1> block(f64 a, f64 b, f64 c, f64 d)
    {
    tensor<f64, 1> t = new tensor<f64, 1>(32);
    t[0] = a;
    t[1] = b;
    t[2] = c;
    t[3] = d;
    return t;
    }

// A decoded value: nan, inf, -inf, 0 (of either sign: the pattern shows
// which), or the value.
void show(f64 v)
    {
    if (v == 0.0)
        Stdio.printf(" 0");
    else if (v != v)
        Stdio.printf(" nan");
    else if (v != 0.0 && v == v * 2.0 && v > 0.0)
        Stdio.printf(" inf");
    else if (v != 0.0 && v == v * 2.0)
        Stdio.printf(" -inf");
    else
        Stdio.printf(" %f", v);
    }

void line(u8* what, u8 s, u8* p, f64 a, f64 b, f64 c, f64 d)
    {
    Stdio.printf("%s: scale %d patterns %x %x %x %x values", what, (i32)s, (i32)p[0], (i32)p[1], (i32)p[2], (i32)p[3]);
    show(a);
    show(b);
    show(c);
    show(d);
    Stdio.printf("\n");
    }

void e4(u8* what, tensor<f64, 1> t)
    {
    tensor<mxfp8, 1> q = (tensor<mxfp8, 1>)t;
    tensor<f64, 1> r = (tensor<f64, 1>)q;
    line(what, q.scales()[0], (u8*)q.elements().data(), r[0], r[1], r[2], r[3]);
    }

void e5(u8* what, tensor<f64, 1> t)
    {
    tensor<mxfp8e5, 1> q = (tensor<mxfp8e5, 1>)t;
    tensor<f64, 1> r = (tensor<f64, 1>)q;
    line(what, q.scales()[0], (u8*)q.elements().data(), r[0], r[1], r[2], r[3]);
    }

// f4: two elements to a byte, so the four patterns are unpacked.
void fp4(u8* what, tensor<f64, 1> t)
    {
    tensor<mxfp4, 1> q = (tensor<mxfp4, 1>)t;
    tensor<f64, 1> r = (tensor<f64, 1>)q;
    u8* b = q.elements().bytes();
    u8 p[4];
    p[0] = b[0] & 15;
    p[1] = b[0] >> 4;
    p[2] = b[1] & 15;
    p[3] = b[1] >> 4;
    line(what, q.scales()[0], &p[0], r[0], r[1], r[2], r[3]);
    }

void i8s(u8* what, tensor<f64, 1> t)
    {
    tensor<mxint8, 1> q = (tensor<mxint8, 1>)t;
    tensor<f64, 1> r = (tensor<f64, 1>)q;
    line(what, q.scales()[0], (u8*)q.elements().data(), r[0], r[1], r[2], r[3]);
    }

i32 main(void)
    {
    f64 inf = twoTo(1000) * twoTo(1000);
    // A positive quiet NaN by its bits: inf - inf is negative on x86-64.
    u64 nanBits = $7FF8000000000000;
    f64 nan = *(f64*)&nanBits;
    tensor<f64, 1> t = block(nan, 1.0, 2.0, -0.5);
    e4("f8 nan", t);
    e5("e5m2 nan", t);
    fp4("f4 nan", t);
    i8s("i8 nan", t);
    t = block(inf, 0.0 - inf, 3.0, 0.25);
    e4("f8 inf", t);
    e5("e5m2 inf", t);
    fp4("f4 inf", t);
    i8s("i8 inf", t);
    e4("f8 above max", block(500.0, 464.0, 456.0, -470.0));
    e5("e5m2 above max", block(65000.0, 61440.0, -60000.0, 40000.0));
    fp4("f4 above max", block(7.5, 6.9, 5.0, -7.0));
    i8s("i8 above max", block(1.999, -1.999, 1.9921875, 0.5));
    e4("f8 subnormal", block(1.0, twoTo(-15), twoTo(-18), 3.0 * twoTo(-18)));
    e5("e5m2 subnormal", block(1.0, twoTo(-31), twoTo(-32), 3.0 * twoTo(-32)));
    fp4("f4 subnormal", block(4.0, 0.25, 0.3, 0.75));
    i8s("i8 small", block(1.0, 1.0 / 128.0, 3.0 / 128.0, -5.0 / 128.0));
    t = block(0.0, 0.0 * -1.0, 0.0, 0.0);
    e4("f8 zero", t);
    e5("e5m2 zero", t);
    fp4("f4 zero", t);
    i8s("i8 zero", t);
    // Far below 1e-4: amax 2^-140 (an f32 subnormal) takes the scale of 1e-4,
    // and every element rounds to zero.
    t = block(twoTo(-140), twoTo(-141), 0.0 - twoTo(-140), 0.0);
    e4("f8 tiny", t);
    e5("e5m2 tiny", t);
    fp4("f4 tiny", t);
    i8s("i8 tiny", t);
    // Above f32's range: an f64 source saturates at scale 254.
    tensor<mxfp8, 1> big = (tensor<mxfp8, 1>)block(twoTo(200), 1.0, 0.0, 0.0);
    tensor<f64, 1> bd = (tensor<f64, 1>)big;
    tensor<f32, 1> bf = (tensor<f32, 1>)big;
    Stdio.printf("f8 huge: scale %d, f64 %d, f32 %d\n", (i32)big.scales()[0], (i32)(bd[0] == 448.0 * twoTo(127)),
                 (i32)((f64)bf[0] == inf));
    // So the tiny block reads back as zeros in f32 too.
    tensor<mxfp8e5, 1> tq = (tensor<mxfp8e5, 1>)block(twoTo(-140), twoTo(-141), 0.0, 0.0);
    tensor<f32, 1> tf = (tensor<f32, 1>)tq;
    Stdio.printf("e5m2 tiny in f32: %d %d\n", (i32)((f64)tf[0] == twoTo(-140)), (i32)((f64)tf[1] == twoTo(-141)));
    // A new tensor: zero elements, scale 0 (2^-127).
    tensor<mxfp4, 2> z = new tensor<mxfp4, 2>(2, 40);
    tensor<u8, 2> zs = z.scales();
    Stdio.printf("new: %f %f scales %d %d %d %d, %d x %d\n", (f64)z[0, 0], (f64)z[1, 39], (i32)zs[0, 0], (i32)zs[0, 1],
                 (i32)zs[1, 0], (i32)zs[1, 1], (i32)zs.shape(0), (i32)zs.shape(1));
    return 0;
    }
