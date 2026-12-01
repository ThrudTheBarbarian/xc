// tensor_reassign.xc — a tensor variable that starts as a call's result and is
// then assigned whole: from another call's result, from copy(), from another
// variable and from a view. Each assignment replaces what the variable held,
// and a write that reads the variable itself (whole or through a slice) then
// works on the new value. TensorStorage.live() counts the storages alive.
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"

tensor<f32, 2> make(f32 v)
    {
    tensor<f32, 2> t = new tensor<f32, 2>(2, 3);
    for (u64 i = 0; i < 2; i++)
        for (u64 j = 0; j < 3; j++)
            t[i, j] = v + (f32)(i * 3 + j);
    return t;
    }

// Reassigned from a call's result before it is returned.
tensor<f32, 2> remade(tensor<f32, 2> x, f32 v)
    {
    tensor<f32, 2> r = x.copy();
    r = make(v);
    r[.., ..] = r + r;
    return r;
    }

// …and through one more call.
tensor<f32, 2> outer(tensor<f32, 2> x, f32 v)
    {
    return remade(x, v);
    }

void live(u8* at)
    {
    Stdio.printf("%s %d\n", at, (i16)TensorStorage.live());
    }

void show(u8* at, tensor<f32, 2> t)
    {
    Stdio.printf("%s %d %d %d %d %d %d\n", at, (i16)t[0, 0], (i16)t[0, 1], (i16)t[0, 2], (i16)t[1, 0], (i16)t[1, 1],
                 (i16)t[1, 2]);
    }

i32 main(void)
    {
    live("start");
    tensor<f32, 2> x = make(0.0);
    tensor<f32, 2> g = make(10.0);
    live("made");

    // From a call's result, then a whole write that reads itself.
    tensor<f32, 2> y = x.copy();
    y = make(20.0);
    y[.., ..] = y * 2.0;
    show("call", y);
    live("call");

    // From copy(), then a sliced write that reads itself.
    tensor<f32, 2> c = x.copy();
    c = g.copy();
    c[1, ..] = c[1, ..] + c[0, ..];
    show("copy", c);
    show("g", g);
    live("copy");

    // From another variable: the two share a storage.
    tensor<f32, 2> v = x.copy();
    v = g;
    v[.., ..] = v - 10.0;
    show("variable", v);
    show("g", g);
    live("variable");

    // From a view: a slice of x, and x's transpose.
    tensor<f32, 2> w = g.copy();
    w = x[.., 1..];
    w[.., ..] = w * 3.0 + w;
    Stdio.printf("view %d %d %d %d\n", (i16)w[0, 0], (i16)w[0, 1], (i16)w[1, 0], (i16)w[1, 1]);
    show("x", x);
    tensor<f32, 2> u = make(1.0);
    u = x.transpose();
    u[.., ..] = u + 1.0;
    show("x", x);
    live("view");

    // In a loop: each round replaces the last round's value.
    tensor<f32, 2> l = x.copy();
    for (i32 i = 0; i < 4; i++)
        {
        l = make((f32)i);
        l[.., ..] = l * l;
        l[0, ..] = l[0, ..] + l[1, ..];
        tensor<f32, 2> k = l.copy();
        k = make((f32)(i + 1));
        k[.., ..] = k + l;
        if (i == 3)
            {
            show("loop", l);
            show("inner", k);
            }
        }
    live("loop");

    // Returned after a reassignment, through one call and through two.
    tensor<f32, 2> r = remade(x, 5.0);
    show("returned", r);
    r = outer(r, 7.0);
    r[.., ..] = r * 0.5;
    show("outer", r);
    live("returned");
    return 0;
    }
