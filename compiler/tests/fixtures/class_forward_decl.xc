// class_forward_decl.xc — `class X;` declares a class whose declaration comes
// later (#1755): a pointer to it is a type before then, and once the class is
// declared every use of it works.
#import "Stdio.xc"

class Gadget;

Gadget* keep(Gadget* g) { return g; }       // only a pointer: no layout needed

class Holder { Gadget* g; }                  // a field of the pointer type

class Gadget { i32 v; void init(i32 x) { v = x; } i32 twice(void) { return v * 2; } }

i32 main(void)
{
    Holder* h = new Holder();
    h.g = keep(new Gadget(21));
    Stdio.printf("%d %d\n", h.g.twice(), keep(nil) == nil ? 1 : 0);
    return 0;
}
