// c', d': field reads, and the reader an argument of a method call: one kernel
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

class Var
    {
    tensor<f32, 2> value;
    tensor<f32, 2> grad;
    f64 total;

    void addGrad(tensor<f32, 2> g, bool acc)
        {
        total = total + sum(g);
        }
    }

class SiluOp
    {
    Var* a;

    void backward(Var* out)
        {
        tensor<f32, 2> x = a.value;
        tensor<f32, 2> s = 1.0 / (1.0 + Math.exp(-x));
        a.addGrad(out.grad * s * (1.0 + x * (1.0 - s)), true);
        }
    }

i32 main()
    {
    tensor<f32, 2> x = new tensor<f32, 2>(256, 256);
    tensor<f32, 2> dy = new tensor<f32, 2>(256, 256);
    tensor<f32, 2> dx = new tensor<f32, 2>(256, 256);
    fill(x, 7, 3, 0.25);
    fill(dy, 1, 5, 0.125);
    fill(dx, 2, 1, 0.0625);
    Var* v = new Var();
    Var* o = new Var();
    v.value = x;
    o.grad = dy;
    SiluOp* op = new SiluOp();
    op.a = v;
    op.backward(o);
    Stdio.printf("%.6f\n", v.total);
    return 0;
    }
