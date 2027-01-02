// A tensor statement that is a loop's or an if's whole body, braces or not,
// is written as a region (#2116) when optimising, and is never joined with
// the statement after the loop or the if, which runs once, after it. The
// results are -O0's (no regions).
#import "Foundation.xc"

f64 sum2(tensor<f32, 2> t)
    {
    f64 s = 0.0;
    for (u64 i = 0; i < t._shape[0]; i++)
        for (u64 j = 0; j < t._shape[1]; j++)
            s = s + (f64)t[i, j] * (f64)((i * 5 + j) % 7 + 1);
    return s;
    }

i32 main()
    {
    tensor<f32, 2> a = new tensor<f32, 2>(256, 256) + 0.5;
    tensor<f32, 2> b = new tensor<f32, 2>(256, 256) + 1.25;
    tensor<f32, 2> d = new tensor<f32, 2>(256, 256);
    tensor<f32, 2> e = new tensor<f32, 2>(256, 256);
    for (i32 k = 0; k < 3; k++)
        d += a * b;
    e += d * 2.0;                       // after the loop: once
    Stdio.printf("for %.4f %.4f\n", sum2(d), sum2(e));

    i32 w = 0;
    while (w < 2)
        {
        w = w + 1;
        }
    while (w < 4)
        w = w + 1;
    if (w == 4)
        d -= b;
    else
        d += b;
    e -= d;                             // after the if: once
    Stdio.printf("if %.4f %.4f\n", sum2(d), sum2(e));

    if (w != 4)
        d += a;
    else
        d -= a * 0.5;
    e += a;
    Stdio.printf("else %.4f %.4f\n", sum2(d), sum2(e));
    return 0;
    }
