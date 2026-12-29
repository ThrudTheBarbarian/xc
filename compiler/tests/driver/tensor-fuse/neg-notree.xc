// b: X a call's result, not an element-wise tree: two kernels
#import "Foundation.xc"
#import "Math.xc"

void fill(tensor<f32, 2> t, i64 a, i64 b, f32 k)
    {
    for (u64 i = 0; i < 256; i++)
        for (u64 j = 0; j < 256; j++)
            t[i, j] = (f32)((i64)(i * (u64)a + j * (u64)b) % 23 - 11) * k;
    }

f64 sum(tensor<f32, 2> t)
    {
    f64 s = 0.0;
    for (u64 i = 0; i < 256; i++)
        for (u64 j = 0; j < 256; j++)
            s = s + (f64)t[i, j] * (f64)(i + 2 * j + 1);
    return s;
    }

tensor<f32, 2> twice(tensor<f32, 2> t)
    {
    return t * 2.0;
    }

void step(tensor<f32, 2> x, tensor<f32, 2> dy, tensor<f32, 2> dx)
    {
    tensor<f32, 2> s = twice(x);
    dx += s * dy;
    }

i32 main()
    {
    tensor<f32, 2> x = new tensor<f32, 2>(256, 256);
    tensor<f32, 2> dy = new tensor<f32, 2>(256, 256);
    tensor<f32, 2> dx = new tensor<f32, 2>(256, 256);
    fill(x, 7, 3, 0.25);
    fill(dy, 1, 5, 0.125);
    fill(dx, 2, 1, 0.0625);
    step(x, dy, dx);
    Stdio.printf("%.6f\n", sum(dx));
    return 0;
    }
