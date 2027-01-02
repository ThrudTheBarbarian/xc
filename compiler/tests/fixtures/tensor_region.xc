// Element-wise tensor statements written at their site as regions (#2116),
// when optimising: each path of a region, with the same results as at -O0
// (no regions). A region computes in place when every operand is contiguous
// and of the result's shape and none shares a destination's storage, and
// 32768 elements or more; else it calls the statement's kernel. Adjacent
// statements of one shape share one loop, a new tensor read by the next
// statement from the element just computed.
#import "Foundation.xc"
#import "Math.xc"

f64 sum2(tensor<f32, 2> t)
    {
    f64 s = 0.0;
    for (u64 i = 0; i < t._shape[0]; i++)
        for (u64 j = 0; j < t._shape[1]; j++)
            s = s + (f64)t[i, j] * (f64)((i * 7 + j * 3) % 11 + 1);
    return s;
    }

i32 main()
    {
    tensor<f32, 2> a = new tensor<f32, 2>(256, 256) + 1.5;      // flat, new
    tensor<f32, 2> b = new tensor<f32, 2>(256, 256) + 2.0;      // joined with a's
    for (u64 i = 0; i < 256; i++)
        for (u64 j = 0; j < 256; j++)
            {
            a[i, j] = (f32)((i * 13 + j) % 17) * 0.25 - 1.0;
            b[i, j] = (f32)((i + j * 5) % 23) * 0.125 + 0.5;
            }
    tensor<f32, 2> d = new tensor<f32, 2>(256, 256);
    d += a * b;                                  // set, compound
    tensor<f32, 2> s = a * b + 0.25;             // joined: new
    d[.., ..] = s - a;                           // joined: reads s's element
    Stdio.printf("chain %.4f %.4f\n", sum2(d), sum2(s));

    // A new tensor read by the next statement and by a later one.
    tensor<f32, 2> g = 1.0 / (1.0 + Math.exp(-a));
    tensor<f32, 2> h = g * b - g;
    Stdio.printf("sigmoid %.4f %.4f\n", sum2(g), sum2(h));

    // An operand over the destination's storage: the kernel (its alias path).
    d += d * 0.5;
    Stdio.printf("alias %.4f\n", sum2(d));

    // A broadcast operand: the kernel.
    tensor<f32, 1> row = new tensor<f32, 1>(256) + 3.0;
    tensor<f32, 2> e = a + row;
    Stdio.printf("broadcast %.4f\n", sum2(e));

    // Too small for a block: the kernel.
    tensor<f32, 2> x = new tensor<f32, 2>(8, 8) + 1.0;
    tensor<f32, 2> y = x * 3.0 - 1.0;
    Stdio.printf("small %.4f\n", sum2(y));

    // Adjacent statements of different shapes: each as its own.
    tensor<f32, 2> p = a * 2.0;
    tensor<f32, 2> q = x + 4.0;
    Stdio.printf("shapes %.4f %.4f\n", sum2(p), sum2(q));

    // A view as the destination: written through the view.
    tensor<f32, 2> w = new tensor<f32, 2>(256, 512);
    w[.., 0..256] = a + b;
    Stdio.printf("view %.4f\n", sum2(w));
    return 0;
    }
