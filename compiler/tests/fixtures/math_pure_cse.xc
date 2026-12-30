// A Math function called twice on the same argument, in one block or in a
// block and one it dominates, is computed once (#2117): the values are the
// ones each call gives.
#import "Foundation.xc"
#import "Math.xc"

f32 sigmoidGrad(f32 x)
    {
    f32 s = 1.0 / (1.0 + Math.exp(-x));
    f32 t = 1.0 / (1.0 + Math.exp(-x));
    return s * (1.0 - t);
    }

f64 branchy(f64 a, f64 b, bool more)
    {
    f64 p = Math.pow(a, b) + Math.sin(a);
    if (more)
        return p + Math.pow(a, b) * Math.sin(a);
    return p;
    }

f64 noMerge(f64 a)
    {
    // different arguments: two calls
    return Math.cos(a) + Math.cos(a + 1.0);
    }

i32 main()
    {
    f64 acc = 0.0;
    for (i32 i = -8; i <= 8; i++)
        {
        f32 x = (f32)i * 0.375;
        acc = acc + (f64)sigmoidGrad(x);
        acc = acc + branchy((f64)i * 0.25 + 3.0, 1.5, (i % 2) == 0);
        acc = acc + noMerge((f64)i * 0.5);
        }
    Stdio.printf("%.9f\n", acc);
    Stdio.printf("%.9f %.9f\n", (f64)sigmoidGrad(0.5), branchy(2.0, 3.0, true));
    return 0;
    }
