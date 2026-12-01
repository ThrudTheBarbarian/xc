// A global instance is not a reference: `Box* q = g;` is refused, and `&g` is the reference (#892).
// xtc: error "initialiser: 'g' holds a 'Box' by value and is not a reference; write '&g' for a reference to it"
#import "Stdio.xc"
class Obj { u32 v; void init(u32 x) { v = x; } }
class Box
    {
    Obj* o;
    void init(void) { o = new Obj(7); }
    }
Box g;
i32 main(void)
{
    Box* q = g;
    Stdio.printf("%u\n", q.o.v);
    return 0;
}
