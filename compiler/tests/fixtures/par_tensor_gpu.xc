// par_tensor_gpu.xc — par blocks over tensors on the GPU against the CPU, bit
// for bit. For each element type a block computes from three operands seen
// through views (a transposed tensor, a slice one row down, a row broadcast
// over every row) once with :device(cpu) and once with :device(gpu), each into
// a destination of its own, and the two are compared byte for byte. Integers
// add, multiply and take a remainder; floats add, multiply, divide and take
// square roots; f16, bf16 and f8 round each operation to their pack; bool
// combines. An f4 tensor and its transpose are read into f32, and a rank-3
// permute is read. The goal is accuracy, so neither side fuses or
// approximates. On a target with no GPU both blocks run on the CPU, and the
// output is the same; a double block stays on the CPU of an Apple GPU, and
// on Vulkan alone, whose double square root is not exact.
//xtc-na: xt6502, m68k — par has no threads there
//xtc-warn: it uses double
//xtc-warn: it takes a square root, which a Vulkan GPU does not round exactly
#define ENABLE_64BIT 1
#import "Stdio.xc"
#import "Math.xc"
#import "Par.xc"

#define RR 96
#define CC 80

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

// A float with a few bits of fraction, from -125 to 125.
f32 val(void)
{
    return (f32)((i32)(next() % 2001) - 1000) * 0.125;
}

u64 differ(u8* a, u8* b, u64 n)
{
    u64 bad = 0;
    for (u64 k = 0; k < n; k++)
        if (a[k] != b[k])
            bad++;
    return bad;
}

u64 test_i8(void)
{
    tensor<i8, 2> x = new tensor<i8, 2>(RR, CC);
    tensor<i8, 2> y = new tensor<i8, 2>(CC, RR);
    tensor<i8, 1> z = new tensor<i8, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (i8)next();
            y[j, i] = (i8)next();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (i8)next();
    tensor<i8, 2> yt = y.transpose();
    tensor<i8, 2> xs = x[1.., ..];
    tensor<i8, 2> zb = z.broadcast(RR, CC);
    tensor<i8, 2> dc = new tensor<i8, 2>(RR, CC);
    tensor<i8, 2> dg = new tensor<i8, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (i8)15) + (i8)1);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (i8)15) + (i8)1);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(i8));
}

u64 test_u8(void)
{
    tensor<u8, 2> x = new tensor<u8, 2>(RR, CC);
    tensor<u8, 2> y = new tensor<u8, 2>(CC, RR);
    tensor<u8, 1> z = new tensor<u8, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (u8)next();
            y[j, i] = (u8)next();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (u8)next();
    tensor<u8, 2> yt = y.transpose();
    tensor<u8, 2> xs = x[1.., ..];
    tensor<u8, 2> zb = z.broadcast(RR, CC);
    tensor<u8, 2> dc = new tensor<u8, 2>(RR, CC);
    tensor<u8, 2> dg = new tensor<u8, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (u8)15) + (u8)1);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (u8)15) + (u8)1);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(u8));
}

u64 test_i16(void)
{
    tensor<i16, 2> x = new tensor<i16, 2>(RR, CC);
    tensor<i16, 2> y = new tensor<i16, 2>(CC, RR);
    tensor<i16, 1> z = new tensor<i16, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (i16)next();
            y[j, i] = (i16)next();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (i16)next();
    tensor<i16, 2> yt = y.transpose();
    tensor<i16, 2> xs = x[1.., ..];
    tensor<i16, 2> zb = z.broadcast(RR, CC);
    tensor<i16, 2> dc = new tensor<i16, 2>(RR, CC);
    tensor<i16, 2> dg = new tensor<i16, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (i16)15) + (i16)1);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (i16)15) + (i16)1);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(i16));
}

u64 test_u16(void)
{
    tensor<u16, 2> x = new tensor<u16, 2>(RR, CC);
    tensor<u16, 2> y = new tensor<u16, 2>(CC, RR);
    tensor<u16, 1> z = new tensor<u16, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (u16)next();
            y[j, i] = (u16)next();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (u16)next();
    tensor<u16, 2> yt = y.transpose();
    tensor<u16, 2> xs = x[1.., ..];
    tensor<u16, 2> zb = z.broadcast(RR, CC);
    tensor<u16, 2> dc = new tensor<u16, 2>(RR, CC);
    tensor<u16, 2> dg = new tensor<u16, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (u16)15) + (u16)1);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (u16)15) + (u16)1);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(u16));
}

u64 test_i32(void)
{
    tensor<i32, 2> x = new tensor<i32, 2>(RR, CC);
    tensor<i32, 2> y = new tensor<i32, 2>(CC, RR);
    tensor<i32, 1> z = new tensor<i32, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (i32)next();
            y[j, i] = (i32)next();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (i32)next();
    tensor<i32, 2> yt = y.transpose();
    tensor<i32, 2> xs = x[1.., ..];
    tensor<i32, 2> zb = z.broadcast(RR, CC);
    tensor<i32, 2> dc = new tensor<i32, 2>(RR, CC);
    tensor<i32, 2> dg = new tensor<i32, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (i32)15) + (i32)1);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (i32)15) + (i32)1);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(i32));
}

u64 test_u32(void)
{
    tensor<u32, 2> x = new tensor<u32, 2>(RR, CC);
    tensor<u32, 2> y = new tensor<u32, 2>(CC, RR);
    tensor<u32, 1> z = new tensor<u32, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (u32)next();
            y[j, i] = (u32)next();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (u32)next();
    tensor<u32, 2> yt = y.transpose();
    tensor<u32, 2> xs = x[1.., ..];
    tensor<u32, 2> zb = z.broadcast(RR, CC);
    tensor<u32, 2> dc = new tensor<u32, 2>(RR, CC);
    tensor<u32, 2> dg = new tensor<u32, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (u32)15) + (u32)1);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (u32)15) + (u32)1);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(u32));
}

u64 test_i64(void)
{
    tensor<i64, 2> x = new tensor<i64, 2>(RR, CC);
    tensor<i64, 2> y = new tensor<i64, 2>(CC, RR);
    tensor<i64, 1> z = new tensor<i64, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (i64)next();
            y[j, i] = (i64)next();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (i64)next();
    tensor<i64, 2> yt = y.transpose();
    tensor<i64, 2> xs = x[1.., ..];
    tensor<i64, 2> zb = z.broadcast(RR, CC);
    tensor<i64, 2> dc = new tensor<i64, 2>(RR, CC);
    tensor<i64, 2> dg = new tensor<i64, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (i64)15) + (i64)1);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (i64)15) + (i64)1);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(i64));
}

u64 test_u64(void)
{
    tensor<u64, 2> x = new tensor<u64, 2>(RR, CC);
    tensor<u64, 2> y = new tensor<u64, 2>(CC, RR);
    tensor<u64, 1> z = new tensor<u64, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (u64)next();
            y[j, i] = (u64)next();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (u64)next();
    tensor<u64, 2> yt = y.transpose();
    tensor<u64, 2> xs = x[1.., ..];
    tensor<u64, 2> zb = z.broadcast(RR, CC);
    tensor<u64, 2> dc = new tensor<u64, 2>(RR, CC);
    tensor<u64, 2> dg = new tensor<u64, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (u64)15) + (u64)1);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) % ((yt[i, j] & (u64)15) + (u64)1);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(u64));
}

u64 test_f32(void)
{
    tensor<f32, 2> x = new tensor<f32, 2>(RR, CC);
    tensor<f32, 2> y = new tensor<f32, 2>(CC, RR);
    tensor<f32, 1> z = new tensor<f32, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (f32)val();
            y[j, i] = (f32)val();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (f32)val();
    tensor<f32, 2> yt = y.transpose();
    tensor<f32, 2> xs = x[1.., ..];
    tensor<f32, 2> zb = z.broadcast(RR, CC);
    tensor<f32, 2> dc = new tensor<f32, 2>(RR, CC);
    tensor<f32, 2> dg = new tensor<f32, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = (x[i, j] * yt[i, j] + zb[i, j]) / (Math.abs(i + 1 < RR ? xs[i, j] : x[0, j]) + 1.5) - Math.sqrt(Math.abs(yt[i, j]));
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = (x[i, j] * yt[i, j] + zb[i, j]) / (Math.abs(i + 1 < RR ? xs[i, j] : x[0, j]) + 1.5) - Math.sqrt(Math.abs(yt[i, j]));
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(f32));
}

u64 test_f64(void)
{
    tensor<f64, 2> x = new tensor<f64, 2>(RR, CC);
    tensor<f64, 2> y = new tensor<f64, 2>(CC, RR);
    tensor<f64, 1> z = new tensor<f64, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (f64)val();
            y[j, i] = (f64)val();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (f64)val();
    tensor<f64, 2> yt = y.transpose();
    tensor<f64, 2> xs = x[1.., ..];
    tensor<f64, 2> zb = z.broadcast(RR, CC);
    tensor<f64, 2> dc = new tensor<f64, 2>(RR, CC);
    tensor<f64, 2> dg = new tensor<f64, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = (x[i, j] * yt[i, j] + zb[i, j]) / (Math.abs(i + 1 < RR ? xs[i, j] : x[0, j]) + 1.5d) - Math.sqrt(Math.abs(yt[i, j]));
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = (x[i, j] * yt[i, j] + zb[i, j]) / (Math.abs(i + 1 < RR ? xs[i, j] : x[0, j]) + 1.5d) - Math.sqrt(Math.abs(yt[i, j]));
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(f64));
}

u64 test_f16(void)
{
    tensor<f16, 2> x = new tensor<f16, 2>(RR, CC);
    tensor<f16, 2> y = new tensor<f16, 2>(CC, RR);
    tensor<f16, 1> z = new tensor<f16, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (f16)val();
            y[j, i] = (f16)val();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (f16)val();
    tensor<f16, 2> yt = y.transpose();
    tensor<f16, 2> xs = x[1.., ..];
    tensor<f16, 2> zb = z.broadcast(RR, CC);
    tensor<f16, 2> dc = new tensor<f16, 2>(RR, CC);
    tensor<f16, 2> dg = new tensor<f16, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) / (zb[i, j] * zb[i, j] + 2.0);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) / (zb[i, j] * zb[i, j] + 2.0);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(f16));
}

u64 test_bf16(void)
{
    tensor<bf16, 2> x = new tensor<bf16, 2>(RR, CC);
    tensor<bf16, 2> y = new tensor<bf16, 2>(CC, RR);
    tensor<bf16, 1> z = new tensor<bf16, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (bf16)val();
            y[j, i] = (bf16)val();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (bf16)val();
    tensor<bf16, 2> yt = y.transpose();
    tensor<bf16, 2> xs = x[1.., ..];
    tensor<bf16, 2> zb = z.broadcast(RR, CC);
    tensor<bf16, 2> dc = new tensor<bf16, 2>(RR, CC);
    tensor<bf16, 2> dg = new tensor<bf16, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) / (zb[i, j] * zb[i, j] + 2.0);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) / (zb[i, j] * zb[i, j] + 2.0);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(bf16));
}

u64 test_f8(void)
{
    tensor<f8, 2> x = new tensor<f8, 2>(RR, CC);
    tensor<f8, 2> y = new tensor<f8, 2>(CC, RR);
    tensor<f8, 1> z = new tensor<f8, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (f8)val();
            y[j, i] = (f8)val();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (f8)val();
    tensor<f8, 2> yt = y.transpose();
    tensor<f8, 2> xs = x[1.., ..];
    tensor<f8, 2> zb = z.broadcast(RR, CC);
    tensor<f8, 2> dc = new tensor<f8, 2>(RR, CC);
    tensor<f8, 2> dg = new tensor<f8, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) / (zb[i, j] * zb[i, j] + 2.0);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) / (zb[i, j] * zb[i, j] + 2.0);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(f8));
}

u64 test_f8_e5m2(void)
{
    tensor<f8:pack(e5m2), 2> x = new tensor<f8:pack(e5m2), 2>(RR, CC);
    tensor<f8:pack(e5m2), 2> y = new tensor<f8:pack(e5m2), 2>(CC, RR);
    tensor<f8:pack(e5m2), 1> z = new tensor<f8:pack(e5m2), 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (f8:pack(e5m2))val();
            y[j, i] = (f8:pack(e5m2))val();
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (f8:pack(e5m2))val();
    tensor<f8:pack(e5m2), 2> yt = y.transpose();
    tensor<f8:pack(e5m2), 2> xs = x[1.., ..];
    tensor<f8:pack(e5m2), 2> zb = z.broadcast(RR, CC);
    tensor<f8:pack(e5m2), 2> dc = new tensor<f8:pack(e5m2), 2>(RR, CC);
    tensor<f8:pack(e5m2), 2> dg = new tensor<f8:pack(e5m2), 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) / (zb[i, j] * zb[i, j] + 2.0);
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = x[i, j] * yt[i, j] + zb[i, j] - (i + 1 < RR ? xs[i, j] : x[0, j]) / (zb[i, j] * zb[i, j] + 2.0);
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(f8:pack(e5m2)));
}

u64 test_bool(void)
{
    tensor<bool, 2> x = new tensor<bool, 2>(RR, CC);
    tensor<bool, 2> y = new tensor<bool, 2>(CC, RR);
    tensor<bool, 1> z = new tensor<bool, 1>(CC);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            x[i, j] = (next() & 1) == 1;
            y[j, i] = (next() & 1) == 1;
            }
    for (u64 j = 0; j < CC; j++)
        z[j] = (next() & 1) == 1;
    tensor<bool, 2> yt = y.transpose();
    tensor<bool, 2> xs = x[1.., ..];
    tensor<bool, 2> zb = z.broadcast(RR, CC);
    tensor<bool, 2> dc = new tensor<bool, 2>(RR, CC);
    tensor<bool, 2> dg = new tensor<bool, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = (x[i, j] && !yt[i, j]) || (zb[i, j] != (i + 1 < RR ? xs[i, j] : x[0, j]));
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = (x[i, j] && !yt[i, j]) || (zb[i, j] != (i + 1 < RR ? xs[i, j] : x[0, j]));
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)sizeof(bool));
}

u64 test_f4(void)
{
    f32 codes[8];
    codes[0] = 0.0;
    codes[1] = 0.5;
    codes[2] = 1.0;
    codes[3] = 1.5;
    codes[4] = 2.0;
    codes[5] = 3.0;
    codes[6] = 4.0;
    codes[7] = 6.0;
    tensor<f4, 2> q = new tensor<f4, 2>(RR, CC);
    tensor<f4, 2> r = new tensor<f4, 2>(CC, RR);
    for (u64 i = 0; i < RR; i++)
        for (u64 j = 0; j < CC; j++)
            {
            f32 a = codes[next() & 7];
            f32 b = codes[next() & 7];
            q[i, j] = (f4)((next() & 8) == 8 ? -a : a);
            r[j, i] = (f4)((next() & 8) == 8 ? -b : b);
            }
    tensor<f4, 2> rt = r.transpose();
    tensor<f32, 2> dc = new tensor<f32, 2>(RR, CC);
    tensor<f32, 2> dg = new tensor<f32, 2>(RR, CC);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dc[i, j] = (f32)q[i, j] * 0.75 + (f32)rt[i, j];
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 i in 0..RR)
            for (u64 j in 0..CC)
                dg[i, j] = (f32)q[i, j] * 0.75 + (f32)rt[i, j];
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)(RR * CC) * (u64)4);
}

u64 test_rank3(void)
{
    tensor<f32, 3> c = new tensor<f32, 3>(6, 10, 12);
    for (u64 i = 0; i < 6; i++)
        for (u64 j = 0; j < 10; j++)
            for (u64 k = 0; k < 12; k++)
                c[i, j, k] = val();
    tensor<f32, 3> cp = c.permute(2, 0, 1);
    tensor<f32, 3> dc = new tensor<f32, 3>(12, 6, 10);
    tensor<f32, 3> dg = new tensor<f32, 3>(12, 6, 10);
    par :device(cpu) :goal(accuracy)
        {
        for (u64 k in 0..12)
            for (u64 i in 0..6)
                for (u64 j in 0..10)
                    dc[k, i, j] = cp[k, i, j] * 3.0 - cp[11 - k, i, 9 - j];
        }
    par :device(gpu) :goal(accuracy)
        {
        for (u64 k in 0..12)
            for (u64 i in 0..6)
                for (u64 j in 0..10)
                    dg[k, i, j] = cp[k, i, j] * 3.0 - cp[11 - k, i, 9 - j];
        }
    return differ((u8*)dc.data(), (u8*)dg.data(), (u64)720 * (u64)4);
}

i32 main(void)
{
    _seed = 2463534242;
    Stdio.printf("i8: %lu bytes differ\n", test_i8());
    Stdio.printf("u8: %lu bytes differ\n", test_u8());
    Stdio.printf("i16: %lu bytes differ\n", test_i16());
    Stdio.printf("u16: %lu bytes differ\n", test_u16());
    Stdio.printf("i32: %lu bytes differ\n", test_i32());
    Stdio.printf("u32: %lu bytes differ\n", test_u32());
    Stdio.printf("i64: %lu bytes differ\n", test_i64());
    Stdio.printf("u64: %lu bytes differ\n", test_u64());
    Stdio.printf("f32: %lu bytes differ\n", test_f32());
    Stdio.printf("f64: %lu bytes differ\n", test_f64());
    Stdio.printf("f16: %lu bytes differ\n", test_f16());
    Stdio.printf("bf16: %lu bytes differ\n", test_bf16());
    Stdio.printf("f8: %lu bytes differ\n", test_f8());
    Stdio.printf("f8:pack(e5m2): %lu bytes differ\n", test_f8_e5m2());
    Stdio.printf("bool: %lu bytes differ\n", test_bool());
    Stdio.printf("f4 read: %lu bytes differ\n", test_f4());
    Stdio.printf("rank 3 permute: %lu bytes differ\n", test_rank3());
    return 0;
}
