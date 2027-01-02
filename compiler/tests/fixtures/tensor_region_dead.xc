// A new tensor read only by the statements joined with it in one region
// (#2116), and named nowhere after them in its block, is dead once the loop
// has read each element: the loop keeps its elements in a local and neither
// stores nor makes it. One named later keeps its store. The results are
// -O0's (no regions).
#import "Foundation.xc"
#import "Math.xc"

f64 sum2(tensor<f32, 2> t)
    {
    f64 s = 0.0;
    for (u64 i = 0; i < t._shape[0]; i++)
        for (u64 j = 0; j < t._shape[1]; j++)
            s = s + (f64)t[i, j] * (f64)((i * 3 + j * 5) % 13 + 1);
    return s;
    }

f64 dead(tensor<f32, 2> a, tensor<f32, 2> b, tensor<f32, 2> h, tensor<f32, 2> e)
    {
    tensor<f32, 2> g = 1.0 / (1.0 + Math.exp(-a));     // read by the next two only
    h[.., ..] = g * b;
    e[.., ..] = g - b * 0.5;
    return sum2(h) + sum2(e);
    }

f64 alive(tensor<f32, 2> a, tensor<f32, 2> b, tensor<f32, 2> h, tensor<f32, 2> e)
    {
    tensor<f32, 2> g = a * a + 0.5;                    // read again below
    h[.., ..] = g * b;
    e[.., ..] = g - b;
    return sum2(h) + sum2(e) + sum2(g);
    }

i32 main()
    {
    tensor<f32, 2> a = new tensor<f32, 2>(256, 256);
    tensor<f32, 2> b = new tensor<f32, 2>(256, 256);
    for (u64 i = 0; i < 256; i++)
        for (u64 j = 0; j < 256; j++)
            {
            a[i, j] = (f32)((i * 11 + j * 7) % 19) * 0.125 - 1.0;
            b[i, j] = (f32)((i + j) % 9) * 0.25 + 0.5;
            }
    tensor<f32, 2> h = new tensor<f32, 2>(256, 256);
    tensor<f32, 2> e = new tensor<f32, 2>(256, 256);
    Stdio.printf("dead %.4f\n", dead(a, b, h, e));
    Stdio.printf("alive %.4f\n", alive(a, b, h, e));
    return 0;
    }
