// A stack instance is not a reference: `Box* q = b;` took its address and released it at the end of q's scope (#892).
// xtc: error "initialiser: 'b' holds a 'Box' by value and is not a reference; write '&b' for a reference to it, which moves it to the heap"
#import "Stdio.xc"
class Obj { u32 v; void init(u32 x) { v = x; } }
class Box
    {
    Obj* o;
    void init(void) { o = new Obj(7); }
    }
i32 main(void)
{
    Box b;
    {
        Box* q = b;
        Stdio.printf("q.o.v %u\n", q.o.v);
    }
    Stdio.printf("b.o.v %u\n", b.o.v);
    return 0;
}
