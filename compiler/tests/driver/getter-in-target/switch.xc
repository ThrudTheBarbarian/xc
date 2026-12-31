// getter-in-target/switch.xc — the getter-in-target warning is on by default
// and -Wno-getter-in-target turns it off (#2134). getter-in-target.sh builds
// this both ways: once with the warning and once without, same program, same
// result.
#import "Stdio.xc"

class Pair { u32 a; u32 b; }

class Box
    {
    Pair p;
    Pair q;
    Pair p() { return q; }
    Pair raw() { return p; }
    }

i32 main(void)
    {
    Box* bx = new Box();
    bx.p.a = 7;
    Stdio.printf("%u %u\n", bx.raw().a, bx.q.a);
    return 0;
    }
