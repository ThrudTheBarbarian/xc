// A stack instance is not a reference: passing it where a `Box*` is expected is refused (#892).
// xtc: error "argument 1 of 'keep': 'b' holds a 'Box' by value and is not a reference; write '&b' for a reference to it, which moves it to the heap"
#import "Stdio.xc"
class Obj { u32 v; void init(u32 x) { v = x; } }
class Box
    {
    Obj* o;
    void init(void) { o = new Obj(7); }
    }
Box* kept;
void keep(Box* p) { kept = p; }
i32 main(void)
{
    Box b;
    keep(b);
    Stdio.printf("%u\n", kept.o.v);
    return 0;
}
