// A by-value parameter is not a reference and has no address one can hold: copy it into a local first (#892).
// xtc: error "initialiser: the parameter 'v' holds a 'Box' by value and is not a reference; copy it into a local (Box c = v;) and write '&c'"
#import "Stdio.xc"
class Obj { u32 v; void init(u32 x) { v = x; } }
class Box
    {
    Obj* o;
    void init(void) { o = new Obj(7); }
    }
u32 read(Box v)
{
    Box* q = v;
    return q.o.v;
}
i32 main(void)
{
    Box b;
    Stdio.printf("%u\n", read(b));
    return 0;
}
