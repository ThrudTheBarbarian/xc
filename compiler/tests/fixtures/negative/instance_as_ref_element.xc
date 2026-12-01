// A stack instance is not a reference: storing it in an array of `Box*` is refused (#892).
// xtc: error "assignment: 'b' holds a 'Box' by value and is not a reference; write '&b' for a reference to it, which moves it to the heap"
#import "Stdio.xc"
class Obj { u32 v; void init(u32 x) { v = x; } }
class Box
    {
    Obj* o;
    void init(void) { o = new Obj(7); }
    }
i32 main(void)
{
    Box* arr[2];
    Box b;
    arr[0] = b;
    Stdio.printf("%u\n", arr[0].o.v);
    return 0;
}
