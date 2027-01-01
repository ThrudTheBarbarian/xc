#import "Foundation.xc"

tensor<f32, 2> g;
i32 gHits = 0;

class Mut
    {
    i32 v;
    i32 bump(i32 o) :operator(self + o)
        {
        g[0, 0] = g[0, 0] + 1.0;
        gHits = gHits + 1;
        return v + o;
        }
    }

class Out { tensor<f32, 2> d; }

void step(tensor<f32, 2> a, tensor<f32, 2> b, Out* o, Mut* m)
    {
    tensor<f32, 2> s = g * b;
    i32 k = m + 1;
    o.d = s + a;
    if (k != 2)
        o.d[0, 0] = (f32)99.0;
    }

i32 main()
    {
    tensor<f32, 2> a = new tensor<f32, 2>(4, 4);
    tensor<f32, 2> b = new tensor<f32, 2>(4, 4);
    Out* o = new Out();
    g = new tensor<f32, 2>(4, 4);
    g[0, 0] = 2.0;
    b[0, 0] = 3.0;
    a[0, 0] = 10.0;
    Mut* m = new Mut();
    m.v = 1;
    step(a, b, o, m);
    Stdio.printf("d=%.1f g=%.1f hits=%d\n", o.d[0, 0], g[0, 0], gHits);
    return 0;
    }
