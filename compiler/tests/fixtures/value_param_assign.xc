// value_param_assign.xc — a class instance taken by value (a tensor, or an
// instance of a user class) arrives as the caller's instance, borrowed. A
// parameter the function assigns to gets an instance of its own: the caller's
// instance and what it refers to are left as they were, and the counts stay
// right whichever path the function takes. Each line checks the storages and
// objects alive, so an early free and a leak both show: a reassigned tensor
// parameter, a user class with an object field, reassignment in a loop and on
// one branch only, the parameter returned after it is reassigned, and one
// assigned from a local of an inner block that has gone.
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"

i32 objs;

class Obj
    {
    i32 id;
    Obj* init(i32 n) { id = n; objs = objs + 1; return self; }
    void dealloc(void) { objs = objs - 1; }
    }

class Holder
    {
    Obj* o;
    i32 n;
    }

i32 live()
    {
    return (i32)TensorStorage.live();
    }

// The issue's case: the copy is the parameter's own, and the caller's storage
// stays alive.
void tensorCopy(tensor<f32, 1> d, tensor<f32, 1> x)
    {
    Stdio.printf("tensorCopy before: live %d\n", live());
    if (x._storage == d._storage)
        x = x.copy();
    x[3] = 9.0;
    Stdio.printf("tensorCopy after: live %d, x[3] %.1f d[3] %.1f\n", live(), (f64)x[3], (f64)d[3]);
    }

// A new storage, written through the parameter.
void tensorNew(tensor<f32, 1> x)
    {
    x = new tensor<f32, 1>(4);
    x[0] = 7.0;
    Stdio.printf("tensorNew: live %d, x[0] %.1f\n", live(), (f64)x[0]);
    }

// Reassigned in a loop, from a slice of itself.
f32 tensorLoop(tensor<f32, 1> x)
    {
    for (i32 i = 0; i < 3; i++)
        x = x[1..];
    Stdio.printf("tensorLoop: live %d, shape %d\n", live(), (i32)x.shape(0));
    return x[0];
    }

// Returned after it is reassigned.
tensor<f32, 1> tensorReturn(tensor<f32, 1> x, bool fresh)
    {
    if (fresh)
        x = new tensor<f32, 1>(2);
    return x;
    }

// A user class with an object field, reassigned from a local of an inner
// block, read after the block.
i32 holderInner(Holder h)
    {
        {
        Holder c;
        c.o = new Obj().init(20);
        c.n = 2;
        h = c;
        }
    Stdio.printf("holderInner: objs %d, h.o %d h.n %d\n", objs, h.o.id, h.n);
    return h.o.id;
    }

// Assigned on one branch only.
i32 holderBranch(Holder h, bool swap)
    {
    if (swap)
        {
        Holder c;
        c.o = new Obj().init(30);
        h = c;
        }
    return h.o.id;
    }

// Reassigned in a loop, each pass dropping the last one's object.
i32 holderLoop(Holder h)
    {
    for (i32 i = 0; i < 3; i++)
        {
        Holder c;
        c.o = new Obj().init(40 + i);
        h = c;
        }
    Stdio.printf("holderLoop: objs %d\n", objs);
    return h.o.id;
    }

// Returned after it is reassigned.
Holder holderReturn(Holder h)
    {
    Holder c;
    c.o = new Obj().init(50);
    h = c;
    return h;
    }

// Assigned from another parameter: a copy, so a later change to the source
// does not show through it.
i32 holderFromParam(Holder h, Holder g)
    {
    h = g;
    g.n = 99;
    return h.n;
    }

i32 main(void)
    {
    tensor<f32, 1> a = new tensor<f32, 1>(10);
    a[3] = 2.0;
    tensorCopy(a, a);
    a[3] = a[3] + 1.0;
    Stdio.printf("caller: live %d, a[3] %.1f\n", live(), (f64)a[3]);

    tensorNew(a);
    Stdio.printf("after tensorNew: live %d, a[0] %.1f\n", live(), (f64)a[0]);

    a[4] = 5.0;
    Stdio.printf("tensorLoop -> %.1f, live %d\n", (f64)tensorLoop(a), live());

    tensor<f32, 1> r = tensorReturn(a, true);
    tensor<f32, 1> s = tensorReturn(a, false);
    Stdio.printf("tensorReturn: live %d, r %d, s[3] %.1f\n", live(), (i32)r.shape(0), (f64)s[3]);

    Holder h;
    h.o = new Obj().init(10);
    h.n = 1;
    Stdio.printf("holderInner -> %d\n", holderInner(h));
    Stdio.printf("caller: objs %d, h.o %d h.n %d\n", objs, h.o.id, h.n);

    Stdio.printf("holderBranch(no) -> %d, objs %d\n", holderBranch(h, false), objs);
    Stdio.printf("holderBranch(yes) -> %d, objs %d\n", holderBranch(h, true), objs);
    Stdio.printf("holderLoop -> %d, objs %d\n", holderLoop(h), objs);

        {
        Holder k = holderReturn(h);
        Stdio.printf("holderReturn: k.o %d, objs %d\n", k.o.id, objs);
        }
    Stdio.printf("after holderReturn: objs %d\n", objs);

    Holder g;
    g.o = new Obj().init(60);
    g.n = 6;
    Stdio.printf("holderFromParam -> %d, objs %d\n", holderFromParam(h, g), objs);
    Stdio.printf("caller: h.o %d h.n %d\n", h.o.id, h.n);
    return 0;
    }
