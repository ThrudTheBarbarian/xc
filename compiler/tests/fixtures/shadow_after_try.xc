// shadow_after_try.xc — #1588. A pointer declared in a `try` with an
// initialiser that may throw, after a tensor of the same name in an earlier
// block: the check after the call unwinds to the handler on its raise path,
// and the names it restores for the rest of the block must include which ones
// are instances, or the pointer was read through its slot as the tensor.
#import "Stdio.xc"
#import "Error.xc"
class E <Error> { String* message(void) { return String.withCString("e"); } }
class Box { i32 v; i32 w; }
Box* make(i32 v) throws { Box* b = new Box(); b.v = v; b.w = 9; return b; }
void show(Box* b) { Stdio.printf("%d %d\n", b.v, b.w); }
void f(bool c) throws
    {
    if (c) { tensor<f32, 2> q = new tensor<f32, 2>(2, 2); q[0, 0] = 3.0; Stdio.printf("tensor %d\n", (i32)q[0, 0]); }
    try { Box* q = make(7); show(q); q = make(8); show(q); } catch (E e) { Stdio.printf("caught\n"); }
    }
i32 main(void)
    {
    try { f(true); f(false); } catch (E e) { }
    return 0;
    }
