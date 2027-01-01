#import "Foundation.xc"

class Holder { tensor<f32, 2> t; }

tensor<f32, 2> g;
Holder* h;

Holder* dest()
    {
    g[0, 0] = g[0, 0] + 1.0;
    return h;
    }

i32 main()
    {
    tensor<f32, 2> a = new tensor<f32, 2>(4, 4);
    tensor<f32, 2> b = new tensor<f32, 2>(4, 4);
    a[0, 0] = 2.0;
    b[0, 0] = 3.0;
    g = a;
    h = new Holder();
    tensor<f32, 2> s = a * b;
    dest().t = s;
    Stdio.printf("a=%.1f g=%.1f h=%.1f\n", a[0, 0], g[0, 0], h.t[0, 0]);
    return 0;
    }
