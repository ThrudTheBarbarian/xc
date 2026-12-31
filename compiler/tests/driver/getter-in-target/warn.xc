// getter-in-target/warn.xc — an assignment whose target reads a field
// through its getter on the way to a member (#2134). Only the last step of
// an assignment target is written; `bx.p` in `bx.p.a = 1` is a read like any
// other, so it calls the getter `p()` and the write lands in what that
// returns. The warnings are checked line for line by getter-in-target.sh, and
// the program runs to show where the writes went.
#import "Stdio.xc"

class Pair { u32 a; u32 b; }

class Box
    {
    Pair p;
    Pair q;
    u32 calls;
    Pair p() { calls = calls + 1; return q; }
    Pair raw() { return p; }
    }

class Prop
    {
    u32 _w;
    u32 w() { return _w; }
    void setW(u32 v) { _w = v; }
    }

i32 main(void)
    {
    Box* bx = new Box();
    bx.p.a = 1;                 // warns: p read through p(), write lands in q.a
    bx.p.a += 2;                // warns: read p() then write its q.a
    u32 r = bx.p.a;             // no warning: an ordinary read
    bx.p = new Pair();          // no warning: p itself is written
    bx.p.b = 5;                 // warns: p read through p(), write lands in q.b
    Prop* pr = new Prop();
    pr.w = 9;                   // no warning: setter setW
    Stdio.printf("%u %u %u %u %u %u %u\n", bx.raw().a, bx.q.a, bx.raw().b, bx.q.b, bx.calls, pr.w, r);
    return 0;
    }
