#import "Foundation.xc"

// tests/driver/self-recv-stack.sh (#2185): once() is called as self.once()
// from twice(), whose receiver b is held by value on the stack, and directly
// on the heap object h. It must not retain self on entry: on b that retain
// bumped a word of the caller's stack and its release could free b's address.
class Box
    {
    i32 v;
    i32 twice() { return self.once() * 2; }
    i32 once() { return v + 1; }
    }
i32 main()
    {
    Box b;
    b.v = 20;
    Box* h = new Box();
    h.v = 1;
    Stdio.printf("%d %d %d\n", b.twice(), h.once(), h.twice());
    return 0;
    }
