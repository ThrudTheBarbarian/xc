// A stack instance is not a reference: passing it to a method's `Box*` parameter is refused (#892).
// xtc: error "argument 1 of 'Holder.take': 'b' holds a 'Box' by value and is not a reference; write '&b' for a reference to it, which moves it to the heap"
#import "Stdio.xc"
class Obj { u32 v; void init(u32 x) { v = x; } }
class Box
    {
    Obj* o;
    void init(void) { o = new Obj(7); }
    }
class Holder
    {
    Box* p;
    void take(Box* x) { p = x; }
    }
i32 main(void)
{
    Holder* h = new Holder();
    Box b;
    h.take(b);
    Stdio.printf("%u\n", h.p.o.v);
    return 0;
}
