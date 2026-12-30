// A block whose result is held by value: a tensor, a class instance and a
// struct (#2119). Each compiles and returns its value, as a function's does.
//xtc-na: xt6502 — tensors are not available on xt6502
#import "Foundation.xc"

class Pair
    {
    u32 a;
    u32 b;
    }

struct Span
    {
    u32 lo;
    u32 hi;
    }

i32 main()
    {
    block make tensor<f32, 2>(u64 n) = { return new tensor<f32, 2>(n, n + 1) + 2.0; };
    tensor<f32, 2> t = make(3);
    Stdio.printf("tensor %lu x %lu, t[2, 3] = %.1f\n", t.shape(0), t.shape(1), (f64)t[2, 3]);

    block pair Pair(u32 x) = { Pair p; p.a = x; p.b = x * (u32)2; return p; };
    Pair p = pair((u32)5);
    Stdio.printf("pair %u %u\n", p.a, p.b);

    block span Span(u32 x) = { Span s; s.lo = x; s.hi = x + (u32)10; return s; };
    Span s = span((u32)7);
    Stdio.printf("span %u %u\n", s.lo, s.hi);
    return 0;
    }
