// An instance held inside another is not a reference, and a pointer into an instance cannot be counted (#892).
// xtc: error "initialiser: a 'Box' held by value is not a reference; copy it into a local (Box c = ...;) and write '&c', or allocate it with new"
#import "Stdio.xc"
class Obj { u32 v; void init(u32 x) { v = x; } }
class Box
    {
    Obj* o;
    void init(void) { o = new Obj(7); }
    }
class Outer { Box inner; }
i32 main(void)
{
    Outer* o = new Outer();
    Box* q = o.inner;
    Stdio.printf("%u\n", q.o.v);
    return 0;
}
