// A getter that returns a class instance by value: a read calls it once and
// gives its result, kept for the statement in a slot of the caller's frame
// (#2121).
#import "Foundation.xc"

class Pair
    {
    u32 a;
    u32 b;
    }

class Box
    {
    Pair p;
    Pair q;
    u32 reads;

    Pair p()
        {
        reads = reads + 1;
        return q;
        }
    }

u32 total(Pair x)
    {
    return x.a * (u32)10 + x.b;
    }

i32 main()
    {
    Box* bx = new Box();
    bx.q.a = (u32)3;
    bx.q.b = (u32)4;
    Pair r = bx.p;
    Stdio.printf("read: %u %u, getter called %u time(s)\n", r.a, r.b, bx.reads);
    Stdio.printf("argument: %u, getter called %u time(s)\n", total(bx.p), bx.reads);
    return 0;
    }
