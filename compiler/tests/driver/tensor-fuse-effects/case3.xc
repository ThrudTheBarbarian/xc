#import "Foundation.xc"

class Holder { tensor<f32, 2> t; }

tensor<f32, 2> g;

class Box
    {
    Holder* _h;
    Holder* holder()
        {
        g[0, 0] = g[0, 0] + 1.0;
        return _h;
        }
    }

i32 main()
    {
    tensor<f32, 2> a = new tensor<f32, 2>(4, 4);
    tensor<f32, 2> b = new tensor<f32, 2>(4, 4);
    a[0, 0] = 2.0;
    b[0, 0] = 3.0;
    g = a;
    Box* x = new Box();
    x._h = new Holder();
    tensor<f32, 2> s = a * b;
    x.holder.t = s;
    Stdio.printf("a=%.1f h=%.1f\n", a[0, 0], x._h.t[0, 0]);
    return 0;
    }
