// A stack instance is not a reference: returning it from a function that returns `Box*` is refused (#892).
// xtc: error "return: 'l' holds a 'Box' by value and is not a reference; write '&l' for a reference to it, which moves it to the heap"
#import "Stdio.xc"
class Obj { u32 v; void init(u32 x) { v = x; } }
class Box
    {
    Obj* o;
    void init(void) { o = new Obj(7); }
    }
Box* make(void)
{
    Box l;
    return l;
}
i32 main(void)
{
    Box* m = make();
    Stdio.printf("%u\n", m.o.v);
    return 0;
}
