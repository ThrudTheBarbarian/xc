// borrowed.xc — check-freed.sh's program of the #2000 shape: a parameter is
// borrowed, and a store through another parameter frees the object it points
// at before its next use.
#import "Foundation.xc"
class Obj { u32 v; void init(u32 x) { v = x; } u32 get(void) { return v; } }
class Holder { Obj* o; }
void use(Obj* o) { Stdio.printf("%lu\n", o.get()); }
void f(Holder* t, Obj* o) { t.o = new Obj((u32)2); use(o); }
i32 main(void)
{
    Holder* t = new Holder();
    t.o = new Obj((u32)1);
    f(t, t.o);
    return 0;
}
