// A read the class answers with a getter that returns a class instance by
// value (here a tensor): the getter is called once per read, and its result
// is what the read gives, as an operand of a tensor expression too (#2121).
//xtc-na: xt6502 — tensors are not available on xt6502
#import "Foundation.xc"

class Var
    {
    tensor<f32, 2> grad;
    tensor<f32, 2> other;
    u32 reads;

    tensor<f32, 2> grad()
        {
        reads = reads + 1;
        return other;
        }
    }

i32 main()
    {
    Var* o = new Var();
    o.grad = new tensor<f32, 2>(2, 2);
    o.other = new tensor<f32, 2>(3, 3);
    for (u64 i = 0; i < 3; i++)
        for (u64 j = 0; j < 3; j++)
            o.other[i, j] = (f32)(i * 3 + j);
    tensor<f32, 2> g = o.grad;
    Stdio.printf("plain read: %lu x %lu, getter called %u time(s)\n", g.shape(0), g.shape(1), o.reads);
    tensor<f32, 2> x = new tensor<f32, 2>(3, 3) + 1.0;
    tensor<f32, 2> d = x * o.grad + 0.5;
    Stdio.printf("operand: %lu x %lu, d[2, 1] = %.1f, getter called %u time(s)\n", d.shape(0), d.shape(1), (f64)d[2, 1], o.reads);
    Stdio.printf("sum %.1f\n", (f64)(d[0, 0] + d[1, 1] + d[2, 2]));
    return 0;
    }
