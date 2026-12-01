// A stack instance is not a reference: storing it in a global pointer, which outlives it, is refused (#892).
// xtc: error "assignment: 'b' holds a 'Box' by value and is not a reference; write '&b' for a reference to it, which moves it to the heap"
#import "Stdio.xc"
class Obj { u32 v; void init(u32 x) { v = x; } }
class Box
    {
    Obj* o;
    void init(void) { o = new Obj(7); }
    }
Box* kept;
void stash(void)
{
    Box b;
    kept = b;
}
i32 main(void)
{
    stash();
    Stdio.printf("%u\n", kept.o.v);
    return 0;
}
