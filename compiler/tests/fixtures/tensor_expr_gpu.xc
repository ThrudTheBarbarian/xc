// tensor_expr_gpu.xc — tensor expressions large enough to leave the calling
// thread (40960 elements), against plain loops that compute the same
// elements one at a time, byte for byte. Where par runs a kernel (the CPU's
// threads, or a GPU under XC_PAR=gpu, which tests/par/threads.sh sets on a
// Mac), its result must be the serial one. For each element type: a new
// result from operands seen through views (a transposed tensor, a slice one
// row down of a larger storage, a row broadcast over every row), a write into
// a slice, a compound assignment, a write whose operand is the destination
// shifted by a row (through a temporary), and one in place with the same
// layout. A float expression calling Math.sin keeps the CPU under the
// default goal. f4 is read into f32 and written as a new result.
//xtc-na: xt6502, m68k — tensors are not available on xt6502; on the ST the 64-bit tests hold eight 320 KB tensors at once, more than a 4 MB machine has free beside the program, and all of them together run past the simulator's two billion instructions
#define ENABLE_64BIT 1
#import "Stdio.xc"
#import "Math.xc"

#define RR 256
#define CC 160

u32 _seed;

u32 next(void)
{
    u32 x = _seed;
    x = x ^ (x << 13);
    x = x ^ (x >> 17);
    x = x ^ (x << 5);
    _seed = x;
    return x;
}

f32 val(void)
{
    return (f32)((i32)(next() % 2001) - 1000) * 0.125;
}

u64 differ(u8* a, u8* b, u64 n)
{
    u64 bad = 0;
    for (u64 k in 0..n) : serial
        if (a[k] != b[k])
            bad++;
    return bad;
}

u64 test_i8(void)
{
    tensor<i8, 2> x0 = new tensor<i8, 2>(RR + 1, CC);
    tensor<i8, 2> y = new tensor<i8, 2>(CC, RR);
    tensor<i8, 1> z = new tensor<i8, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (i8)next();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (i8)next();
    for (u64 j = 0; j < CC; j++)
        z[j] = (i8)next();
    tensor<i8, 2> x = x0[..RR, ..];
    tensor<i8, 2> xs = x0[1.., ..];
    tensor<i8, 2> yt = y.transpose();
    tensor<i8, 2> zb = z.broadcast(RR, CC);
    tensor<i8, 2> want = new tensor<i8, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<i8, 2> r = x * yt + zb - xs % (i8)7;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i8 a = x[i, j];
            i8 b = yt[i, j];
            i8 c = zb[i, j];
            i8 e = xs[i, j];
            want[i, j] = a * b + c - e % (i8)7;
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i8));
    // A write into every element of a destination.
    tensor<i8, 2> d = new tensor<i8, 2>(RR, CC);
    d[.., ..] = x * (i8)3 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i8 a = x[i, j];
            i8 c = zb[i, j];
            want[i, j] = a * (i8)3 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i8));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i8 q = d[i, j];
            i8 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i8));
    // The destination shifted by a row: through a temporary.
    tensor<i8, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i8 p = m[i - 1, j];
            i8 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i8));
    // In place, the same layout: each element read, then written.
    tensor<i8, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i8 p = s[i, j];
            i8 b = yt[i, j];
            want[i, j] = p * (i8)5 + b;
            }
    s[.., ..] = s * (i8)5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i8));
    return bad;
}

u64 test_u8(void)
{
    tensor<u8, 2> x0 = new tensor<u8, 2>(RR + 1, CC);
    tensor<u8, 2> y = new tensor<u8, 2>(CC, RR);
    tensor<u8, 1> z = new tensor<u8, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (u8)next();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (u8)next();
    for (u64 j = 0; j < CC; j++)
        z[j] = (u8)next();
    tensor<u8, 2> x = x0[..RR, ..];
    tensor<u8, 2> xs = x0[1.., ..];
    tensor<u8, 2> yt = y.transpose();
    tensor<u8, 2> zb = z.broadcast(RR, CC);
    tensor<u8, 2> want = new tensor<u8, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<u8, 2> r = x * yt + zb - xs % (u8)7;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u8 a = x[i, j];
            u8 b = yt[i, j];
            u8 c = zb[i, j];
            u8 e = xs[i, j];
            want[i, j] = a * b + c - e % (u8)7;
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u8));
    // A write into every element of a destination.
    tensor<u8, 2> d = new tensor<u8, 2>(RR, CC);
    d[.., ..] = x * (u8)3 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u8 a = x[i, j];
            u8 c = zb[i, j];
            want[i, j] = a * (u8)3 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u8));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u8 q = d[i, j];
            u8 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u8));
    // The destination shifted by a row: through a temporary.
    tensor<u8, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u8 p = m[i - 1, j];
            u8 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u8));
    // In place, the same layout: each element read, then written.
    tensor<u8, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u8 p = s[i, j];
            u8 b = yt[i, j];
            want[i, j] = p * (u8)5 + b;
            }
    s[.., ..] = s * (u8)5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u8));
    return bad;
}

u64 test_i16(void)
{
    tensor<i16, 2> x0 = new tensor<i16, 2>(RR + 1, CC);
    tensor<i16, 2> y = new tensor<i16, 2>(CC, RR);
    tensor<i16, 1> z = new tensor<i16, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (i16)next();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (i16)next();
    for (u64 j = 0; j < CC; j++)
        z[j] = (i16)next();
    tensor<i16, 2> x = x0[..RR, ..];
    tensor<i16, 2> xs = x0[1.., ..];
    tensor<i16, 2> yt = y.transpose();
    tensor<i16, 2> zb = z.broadcast(RR, CC);
    tensor<i16, 2> want = new tensor<i16, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<i16, 2> r = x * yt + zb - xs % (i16)7;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i16 a = x[i, j];
            i16 b = yt[i, j];
            i16 c = zb[i, j];
            i16 e = xs[i, j];
            want[i, j] = a * b + c - e % (i16)7;
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i16));
    // A write into every element of a destination.
    tensor<i16, 2> d = new tensor<i16, 2>(RR, CC);
    d[.., ..] = x * (i16)3 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i16 a = x[i, j];
            i16 c = zb[i, j];
            want[i, j] = a * (i16)3 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i16));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i16 q = d[i, j];
            i16 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i16));
    // The destination shifted by a row: through a temporary.
    tensor<i16, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i16 p = m[i - 1, j];
            i16 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i16));
    // In place, the same layout: each element read, then written.
    tensor<i16, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i16 p = s[i, j];
            i16 b = yt[i, j];
            want[i, j] = p * (i16)5 + b;
            }
    s[.., ..] = s * (i16)5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i16));
    return bad;
}

u64 test_u16(void)
{
    tensor<u16, 2> x0 = new tensor<u16, 2>(RR + 1, CC);
    tensor<u16, 2> y = new tensor<u16, 2>(CC, RR);
    tensor<u16, 1> z = new tensor<u16, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (u16)next();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (u16)next();
    for (u64 j = 0; j < CC; j++)
        z[j] = (u16)next();
    tensor<u16, 2> x = x0[..RR, ..];
    tensor<u16, 2> xs = x0[1.., ..];
    tensor<u16, 2> yt = y.transpose();
    tensor<u16, 2> zb = z.broadcast(RR, CC);
    tensor<u16, 2> want = new tensor<u16, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<u16, 2> r = x * yt + zb - xs % (u16)7;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u16 a = x[i, j];
            u16 b = yt[i, j];
            u16 c = zb[i, j];
            u16 e = xs[i, j];
            want[i, j] = a * b + c - e % (u16)7;
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u16));
    // A write into every element of a destination.
    tensor<u16, 2> d = new tensor<u16, 2>(RR, CC);
    d[.., ..] = x * (u16)3 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u16 a = x[i, j];
            u16 c = zb[i, j];
            want[i, j] = a * (u16)3 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u16));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u16 q = d[i, j];
            u16 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u16));
    // The destination shifted by a row: through a temporary.
    tensor<u16, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u16 p = m[i - 1, j];
            u16 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u16));
    // In place, the same layout: each element read, then written.
    tensor<u16, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u16 p = s[i, j];
            u16 b = yt[i, j];
            want[i, j] = p * (u16)5 + b;
            }
    s[.., ..] = s * (u16)5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u16));
    return bad;
}

u64 test_i32(void)
{
    tensor<i32, 2> x0 = new tensor<i32, 2>(RR + 1, CC);
    tensor<i32, 2> y = new tensor<i32, 2>(CC, RR);
    tensor<i32, 1> z = new tensor<i32, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (i32)next();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (i32)next();
    for (u64 j = 0; j < CC; j++)
        z[j] = (i32)next();
    tensor<i32, 2> x = x0[..RR, ..];
    tensor<i32, 2> xs = x0[1.., ..];
    tensor<i32, 2> yt = y.transpose();
    tensor<i32, 2> zb = z.broadcast(RR, CC);
    tensor<i32, 2> want = new tensor<i32, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<i32, 2> r = x * yt + zb - xs % (i32)7;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i32 a = x[i, j];
            i32 b = yt[i, j];
            i32 c = zb[i, j];
            i32 e = xs[i, j];
            want[i, j] = a * b + c - e % (i32)7;
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i32));
    // A write into every element of a destination.
    tensor<i32, 2> d = new tensor<i32, 2>(RR, CC);
    d[.., ..] = x * (i32)3 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i32 a = x[i, j];
            i32 c = zb[i, j];
            want[i, j] = a * (i32)3 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i32));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i32 q = d[i, j];
            i32 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i32));
    // The destination shifted by a row: through a temporary.
    tensor<i32, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i32 p = m[i - 1, j];
            i32 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i32));
    // In place, the same layout: each element read, then written.
    tensor<i32, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i32 p = s[i, j];
            i32 b = yt[i, j];
            want[i, j] = p * (i32)5 + b;
            }
    s[.., ..] = s * (i32)5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i32));
    return bad;
}

u64 test_u32(void)
{
    tensor<u32, 2> x0 = new tensor<u32, 2>(RR + 1, CC);
    tensor<u32, 2> y = new tensor<u32, 2>(CC, RR);
    tensor<u32, 1> z = new tensor<u32, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (u32)next();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (u32)next();
    for (u64 j = 0; j < CC; j++)
        z[j] = (u32)next();
    tensor<u32, 2> x = x0[..RR, ..];
    tensor<u32, 2> xs = x0[1.., ..];
    tensor<u32, 2> yt = y.transpose();
    tensor<u32, 2> zb = z.broadcast(RR, CC);
    tensor<u32, 2> want = new tensor<u32, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<u32, 2> r = x * yt + zb - xs % (u32)7;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u32 a = x[i, j];
            u32 b = yt[i, j];
            u32 c = zb[i, j];
            u32 e = xs[i, j];
            want[i, j] = a * b + c - e % (u32)7;
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u32));
    // A write into every element of a destination.
    tensor<u32, 2> d = new tensor<u32, 2>(RR, CC);
    d[.., ..] = x * (u32)3 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u32 a = x[i, j];
            u32 c = zb[i, j];
            want[i, j] = a * (u32)3 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u32));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u32 q = d[i, j];
            u32 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u32));
    // The destination shifted by a row: through a temporary.
    tensor<u32, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u32 p = m[i - 1, j];
            u32 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u32));
    // In place, the same layout: each element read, then written.
    tensor<u32, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u32 p = s[i, j];
            u32 b = yt[i, j];
            want[i, j] = p * (u32)5 + b;
            }
    s[.., ..] = s * (u32)5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u32));
    return bad;
}

u64 test_i64(void)
{
    tensor<i64, 2> x0 = new tensor<i64, 2>(RR + 1, CC);
    tensor<i64, 2> y = new tensor<i64, 2>(CC, RR);
    tensor<i64, 1> z = new tensor<i64, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (i64)next();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (i64)next();
    for (u64 j = 0; j < CC; j++)
        z[j] = (i64)next();
    tensor<i64, 2> x = x0[..RR, ..];
    tensor<i64, 2> xs = x0[1.., ..];
    tensor<i64, 2> yt = y.transpose();
    tensor<i64, 2> zb = z.broadcast(RR, CC);
    tensor<i64, 2> want = new tensor<i64, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<i64, 2> r = x * yt + zb - xs % (i64)7;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i64 a = x[i, j];
            i64 b = yt[i, j];
            i64 c = zb[i, j];
            i64 e = xs[i, j];
            want[i, j] = a * b + c - e % (i64)7;
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i64));
    // A write into every element of a destination.
    tensor<i64, 2> d = new tensor<i64, 2>(RR, CC);
    d[.., ..] = x * (i64)3 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i64 a = x[i, j];
            i64 c = zb[i, j];
            want[i, j] = a * (i64)3 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i64));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i64 q = d[i, j];
            i64 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i64));
    // The destination shifted by a row: through a temporary.
    tensor<i64, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i64 p = m[i - 1, j];
            i64 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i64));
    // In place, the same layout: each element read, then written.
    tensor<i64, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            i64 p = s[i, j];
            i64 b = yt[i, j];
            want[i, j] = p * (i64)5 + b;
            }
    s[.., ..] = s * (i64)5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(i64));
    return bad;
}

u64 test_u64(void)
{
    tensor<u64, 2> x0 = new tensor<u64, 2>(RR + 1, CC);
    tensor<u64, 2> y = new tensor<u64, 2>(CC, RR);
    tensor<u64, 1> z = new tensor<u64, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (u64)next();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (u64)next();
    for (u64 j = 0; j < CC; j++)
        z[j] = (u64)next();
    tensor<u64, 2> x = x0[..RR, ..];
    tensor<u64, 2> xs = x0[1.., ..];
    tensor<u64, 2> yt = y.transpose();
    tensor<u64, 2> zb = z.broadcast(RR, CC);
    tensor<u64, 2> want = new tensor<u64, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<u64, 2> r = x * yt + zb - xs % (u64)7;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u64 a = x[i, j];
            u64 b = yt[i, j];
            u64 c = zb[i, j];
            u64 e = xs[i, j];
            want[i, j] = a * b + c - e % (u64)7;
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u64));
    // A write into every element of a destination.
    tensor<u64, 2> d = new tensor<u64, 2>(RR, CC);
    d[.., ..] = x * (u64)3 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u64 a = x[i, j];
            u64 c = zb[i, j];
            want[i, j] = a * (u64)3 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u64));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u64 q = d[i, j];
            u64 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u64));
    // The destination shifted by a row: through a temporary.
    tensor<u64, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u64 p = m[i - 1, j];
            u64 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u64));
    // In place, the same layout: each element read, then written.
    tensor<u64, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            u64 p = s[i, j];
            u64 b = yt[i, j];
            want[i, j] = p * (u64)5 + b;
            }
    s[.., ..] = s * (u64)5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(u64));
    return bad;
}

u64 test_f32(void)
{
    tensor<f32, 2> x0 = new tensor<f32, 2>(RR + 1, CC);
    tensor<f32, 2> y = new tensor<f32, 2>(CC, RR);
    tensor<f32, 1> z = new tensor<f32, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (f32)val();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (f32)val();
    for (u64 j = 0; j < CC; j++)
        z[j] = (f32)val();
    tensor<f32, 2> x = x0[..RR, ..];
    tensor<f32, 2> xs = x0[1.., ..];
    tensor<f32, 2> yt = y.transpose();
    tensor<f32, 2> zb = z.broadcast(RR, CC);
    tensor<f32, 2> want = new tensor<f32, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<f32, 2> r = (x * yt + zb) / (Math.abs(xs) + 1.5) - Math.sqrt(Math.abs(yt));
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f32 a = x[i, j];
            f32 b = yt[i, j];
            f32 c = zb[i, j];
            f32 e = xs[i, j];
            want[i, j] = (a * b + c) / (Math.abs(e) + 1.5) - Math.sqrt(Math.abs(b));
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f32));
    // A write into every element of a destination.
    tensor<f32, 2> d = new tensor<f32, 2>(RR, CC);
    d[.., ..] = x * 3.0 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f32 a = x[i, j];
            f32 c = zb[i, j];
            want[i, j] = a * 3.0 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f32));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f32 q = d[i, j];
            f32 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f32));
    // The destination shifted by a row: through a temporary.
    tensor<f32, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f32 p = m[i - 1, j];
            f32 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f32));
    // In place, the same layout: each element read, then written.
    tensor<f32, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f32 p = s[i, j];
            f32 b = yt[i, j];
            want[i, j] = p * 0.5 + b;
            }
    s[.., ..] = s * 0.5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f32));
    return bad;
}

u64 test_f64(void)
{
    tensor<f64, 2> x0 = new tensor<f64, 2>(RR + 1, CC);
    tensor<f64, 2> y = new tensor<f64, 2>(CC, RR);
    tensor<f64, 1> z = new tensor<f64, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (f64)val();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (f64)val();
    for (u64 j = 0; j < CC; j++)
        z[j] = (f64)val();
    tensor<f64, 2> x = x0[..RR, ..];
    tensor<f64, 2> xs = x0[1.., ..];
    tensor<f64, 2> yt = y.transpose();
    tensor<f64, 2> zb = z.broadcast(RR, CC);
    tensor<f64, 2> want = new tensor<f64, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<f64, 2> r = (x * yt + zb) / (Math.abs(xs) + 1.5d) - Math.sqrt(Math.abs(yt));
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f64 a = x[i, j];
            f64 b = yt[i, j];
            f64 c = zb[i, j];
            f64 e = xs[i, j];
            want[i, j] = (a * b + c) / (Math.abs(e) + 1.5d) - Math.sqrt(Math.abs(b));
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f64));
    // A write into every element of a destination.
    tensor<f64, 2> d = new tensor<f64, 2>(RR, CC);
    d[.., ..] = x * 3.0d + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f64 a = x[i, j];
            f64 c = zb[i, j];
            want[i, j] = a * 3.0d + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f64));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f64 q = d[i, j];
            f64 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f64));
    // The destination shifted by a row: through a temporary.
    tensor<f64, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f64 p = m[i - 1, j];
            f64 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f64));
    // In place, the same layout: each element read, then written.
    tensor<f64, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f64 p = s[i, j];
            f64 b = yt[i, j];
            want[i, j] = p * 0.5d + b;
            }
    s[.., ..] = s * 0.5d + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f64));
    return bad;
}

u64 test_f16(void)
{
    tensor<f16, 2> x0 = new tensor<f16, 2>(RR + 1, CC);
    tensor<f16, 2> y = new tensor<f16, 2>(CC, RR);
    tensor<f16, 1> z = new tensor<f16, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (f16)val();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (f16)val();
    for (u64 j = 0; j < CC; j++)
        z[j] = (f16)val();
    tensor<f16, 2> x = x0[..RR, ..];
    tensor<f16, 2> xs = x0[1.., ..];
    tensor<f16, 2> yt = y.transpose();
    tensor<f16, 2> zb = z.broadcast(RR, CC);
    tensor<f16, 2> want = new tensor<f16, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<f16, 2> r = x * yt + zb - xs / (zb * zb + 2.0);
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f16 a = x[i, j];
            f16 b = yt[i, j];
            f16 c = zb[i, j];
            f16 e = xs[i, j];
            want[i, j] = a * b + c - e / (c * c + 2.0);
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f16));
    // A write into every element of a destination.
    tensor<f16, 2> d = new tensor<f16, 2>(RR, CC);
    d[.., ..] = x * 3.0 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f16 a = x[i, j];
            f16 c = zb[i, j];
            want[i, j] = a * 3.0 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f16));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f16 q = d[i, j];
            f16 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f16));
    // The destination shifted by a row: through a temporary.
    tensor<f16, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f16 p = m[i - 1, j];
            f16 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f16));
    // In place, the same layout: each element read, then written.
    tensor<f16, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f16 p = s[i, j];
            f16 b = yt[i, j];
            want[i, j] = p * 0.5 + b;
            }
    s[.., ..] = s * 0.5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f16));
    return bad;
}

u64 test_bf16(void)
{
    tensor<bf16, 2> x0 = new tensor<bf16, 2>(RR + 1, CC);
    tensor<bf16, 2> y = new tensor<bf16, 2>(CC, RR);
    tensor<bf16, 1> z = new tensor<bf16, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (bf16)val();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (bf16)val();
    for (u64 j = 0; j < CC; j++)
        z[j] = (bf16)val();
    tensor<bf16, 2> x = x0[..RR, ..];
    tensor<bf16, 2> xs = x0[1.., ..];
    tensor<bf16, 2> yt = y.transpose();
    tensor<bf16, 2> zb = z.broadcast(RR, CC);
    tensor<bf16, 2> want = new tensor<bf16, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<bf16, 2> r = x * yt + zb - xs / (zb * zb + 2.0);
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            bf16 a = x[i, j];
            bf16 b = yt[i, j];
            bf16 c = zb[i, j];
            bf16 e = xs[i, j];
            want[i, j] = a * b + c - e / (c * c + 2.0);
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(bf16));
    // A write into every element of a destination.
    tensor<bf16, 2> d = new tensor<bf16, 2>(RR, CC);
    d[.., ..] = x * 3.0 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            bf16 a = x[i, j];
            bf16 c = zb[i, j];
            want[i, j] = a * 3.0 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(bf16));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            bf16 q = d[i, j];
            bf16 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(bf16));
    // The destination shifted by a row: through a temporary.
    tensor<bf16, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            bf16 p = m[i - 1, j];
            bf16 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(bf16));
    // In place, the same layout: each element read, then written.
    tensor<bf16, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            bf16 p = s[i, j];
            bf16 b = yt[i, j];
            want[i, j] = p * 0.5 + b;
            }
    s[.., ..] = s * 0.5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(bf16));
    return bad;
}

u64 test_f8(void)
{
    tensor<f8, 2> x0 = new tensor<f8, 2>(RR + 1, CC);
    tensor<f8, 2> y = new tensor<f8, 2>(CC, RR);
    tensor<f8, 1> z = new tensor<f8, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (f8)val();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (f8)val();
    for (u64 j = 0; j < CC; j++)
        z[j] = (f8)val();
    tensor<f8, 2> x = x0[..RR, ..];
    tensor<f8, 2> xs = x0[1.., ..];
    tensor<f8, 2> yt = y.transpose();
    tensor<f8, 2> zb = z.broadcast(RR, CC);
    tensor<f8, 2> want = new tensor<f8, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<f8, 2> r = x * yt + zb - xs / (zb * zb + 2.0);
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f8 a = x[i, j];
            f8 b = yt[i, j];
            f8 c = zb[i, j];
            f8 e = xs[i, j];
            want[i, j] = a * b + c - e / (c * c + 2.0);
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f8));
    // A write into every element of a destination.
    tensor<f8, 2> d = new tensor<f8, 2>(RR, CC);
    d[.., ..] = x * 3.0 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f8 a = x[i, j];
            f8 c = zb[i, j];
            want[i, j] = a * 3.0 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f8));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f8 q = d[i, j];
            f8 b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f8));
    // The destination shifted by a row: through a temporary.
    tensor<f8, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f8 p = m[i - 1, j];
            f8 c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f8));
    // In place, the same layout: each element read, then written.
    tensor<f8, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f8 p = s[i, j];
            f8 b = yt[i, j];
            want[i, j] = p * 0.5 + b;
            }
    s[.., ..] = s * 0.5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f8));
    return bad;
}

u64 test_f8_e5m2(void)
{
    tensor<f8:pack(e5m2), 2> x0 = new tensor<f8:pack(e5m2), 2>(RR + 1, CC);
    tensor<f8:pack(e5m2), 2> y = new tensor<f8:pack(e5m2), 2>(CC, RR);
    tensor<f8:pack(e5m2), 1> z = new tensor<f8:pack(e5m2), 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (f8:pack(e5m2))val();
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (f8:pack(e5m2))val();
    for (u64 j = 0; j < CC; j++)
        z[j] = (f8:pack(e5m2))val();
    tensor<f8:pack(e5m2), 2> x = x0[..RR, ..];
    tensor<f8:pack(e5m2), 2> xs = x0[1.., ..];
    tensor<f8:pack(e5m2), 2> yt = y.transpose();
    tensor<f8:pack(e5m2), 2> zb = z.broadcast(RR, CC);
    tensor<f8:pack(e5m2), 2> want = new tensor<f8:pack(e5m2), 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<f8:pack(e5m2), 2> r = x * yt + zb - xs / (zb * zb + 2.0);
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f8:pack(e5m2) a = x[i, j];
            f8:pack(e5m2) b = yt[i, j];
            f8:pack(e5m2) c = zb[i, j];
            f8:pack(e5m2) e = xs[i, j];
            want[i, j] = a * b + c - e / (c * c + 2.0);
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f8:pack(e5m2)));
    // A write into every element of a destination.
    tensor<f8:pack(e5m2), 2> d = new tensor<f8:pack(e5m2), 2>(RR, CC);
    d[.., ..] = x * 3.0 + zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f8:pack(e5m2) a = x[i, j];
            f8:pack(e5m2) c = zb[i, j];
            want[i, j] = a * 3.0 + c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f8:pack(e5m2)));
    // A compound assignment, reading the destination.
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f8:pack(e5m2) q = d[i, j];
            f8:pack(e5m2) b = yt[i, j];
            want[i, j] = q + b;
            }
    d += yt;
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f8:pack(e5m2)));
    // The destination shifted by a row: through a temporary.
    tensor<f8:pack(e5m2), 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f8:pack(e5m2) p = m[i - 1, j];
            f8:pack(e5m2) c = zb[i, j];
            want[i, j] = p + c;
            }
    m[1.., ..] = m[..(RR - 1), ..] + zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f8:pack(e5m2)));
    // In place, the same layout: each element read, then written.
    tensor<f8:pack(e5m2), 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f8:pack(e5m2) p = s[i, j];
            f8:pack(e5m2) b = yt[i, j];
            want[i, j] = p * 0.5 + b;
            }
    s[.., ..] = s * 0.5 + yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(f8:pack(e5m2)));
    return bad;
}

u64 test_bool(void)
{
    tensor<bool, 2> x0 = new tensor<bool, 2>(RR + 1, CC);
    tensor<bool, 2> y = new tensor<bool, 2>(CC, RR);
    tensor<bool, 1> z = new tensor<bool, 1>(CC);
    for (u64 i = 0; i < RR + 1; i++)
        for (u64 j = 0; j < CC; j++)
            x0[i, j] = (next() & 1) == 1;
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            y[j, i] = (next() & 1) == 1;
    for (u64 j = 0; j < CC; j++)
        z[j] = (next() & 1) == 1;
    tensor<bool, 2> x = x0[..RR, ..];
    tensor<bool, 2> xs = x0[1.., ..];
    tensor<bool, 2> yt = y.transpose();
    tensor<bool, 2> zb = z.broadcast(RR, CC);
    tensor<bool, 2> want = new tensor<bool, 2>(RR, CC);
    u64 bad = 0;
    // A new result.
    tensor<bool, 2> r = (x == yt) != (zb == xs);
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            bool a = x[i, j];
            bool b = yt[i, j];
            bool c = zb[i, j];
            bool e = xs[i, j];
            want[i, j] = (a == b) != (c == e);
            }
    bad = bad + differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(bool));
    // A write into every element of a destination.
    tensor<bool, 2> d = new tensor<bool, 2>(RR, CC);
    d[.., ..] = x == zb;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            bool a = x[i, j];
            bool c = zb[i, j];
            want[i, j] = a == c;
            }
    bad = bad + differ((u8*)d.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(bool));
    // The destination shifted by a row: through a temporary.
    tensor<bool, 2> m = r.copy();
    for (u64 j in 0..CC) : serial
        want[0, j] = m[0, j];
    for (u64 i in 1..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            bool p = m[i - 1, j];
            bool c = zb[i, j];
            want[i, j] = p != c;
            }
    m[1.., ..] = m[..(RR - 1), ..] != zb[1.., ..];
    bad = bad + differ((u8*)m.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(bool));
    // In place, the same layout: each element read, then written.
    tensor<bool, 2> s = r.copy();
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            bool p = s[i, j];
            bool b = yt[i, j];
            want[i, j] = p == b;
            }
    s[.., ..] = s == yt;
    bad = bad + differ((u8*)s.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)sizeof(bool));
    return bad;
}

u64 test_sin(void)
{
    tensor<f32, 2> x = new tensor<f32, 2>(RR, CC);
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            x[i, j] = val();
    tensor<f32, 2> r = Math.sin(x) * 2.0 + x;
    tensor<f32, 2> want = new tensor<f32, 2>(RR, CC);
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            want[i, j] = Math.sin(x[i, j]) * 2.0 + x[i, j];
    return differ((u8*)r.data(), (u8*)want.data(), (u64)(RR * CC) * (u64)4);
}

u8 nib(tensor<f4, 2> q, u64 i, u64 j)
{
    f4 v = q[i, j];
    f4[] p = &v;
    return *(u8*)p & 15;
}

u64 test_f4(void)
{
    tensor<f32, 2> x = new tensor<f32, 2>(RR, CC);
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            x[i, j] = (f32)((i32)(next() % 25) - 12) * 0.5;
    tensor<f4, 2> q = (tensor<f4, 2>)(x * 0.5);
    tensor<f4, 2> qt = q.transpose().copy().transpose();
    tensor<f32, 2> back = (tensor<f32, 2>)qt * 3.0 + x;
    u64 bad = 0;
    for (u64 i in 0..RR) : serial
        for (u64 j = 0; j < CC; j++)
            {
            f4 e = (f4)(x[i, j] * 0.5);
            f4[] pe = &e;
            if (nib(q, i, j) != (*(u8*)pe & 15))
                bad++;
            f32 bv = (f32)e * 3.0 + x[i, j];
            f32 gv = back[i, j];
            if (*(u32*)&bv != *(u32*)&gv)
                bad++;
            }
    return bad;
}

i32 main(void)
{
    _seed = 88172645;
    Stdio.printf("i8: %lu differ\n", test_i8());
    Stdio.printf("u8: %lu differ\n", test_u8());
    Stdio.printf("i16: %lu differ\n", test_i16());
    Stdio.printf("u16: %lu differ\n", test_u16());
    Stdio.printf("i32: %lu differ\n", test_i32());
    Stdio.printf("u32: %lu differ\n", test_u32());
    Stdio.printf("i64: %lu differ\n", test_i64());
    Stdio.printf("u64: %lu differ\n", test_u64());
    Stdio.printf("f32: %lu differ\n", test_f32());
    Stdio.printf("f64: %lu differ\n", test_f64());
    Stdio.printf("f16: %lu differ\n", test_f16());
    Stdio.printf("bf16: %lu differ\n", test_bf16());
    Stdio.printf("f8: %lu differ\n", test_f8());
    Stdio.printf("f8:pack(e5m2): %lu differ\n", test_f8_e5m2());
    Stdio.printf("bool: %lu differ\n", test_bool());
    Stdio.printf("Math.sin: %lu differ\n", test_sin());
    Stdio.printf("f4: %lu differ\n", test_f4());
    return 0;
}
