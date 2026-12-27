// arc_array_initial_values.xc — a local array of object pointers given
// initial values owns them, as it owns values stored into it later (#1987).
// Each case ends with the count of live objects, which must be back to 0:
//   • initial values only (one borrowed, one a temporary): released at the
//     end of the scope, the borrowed one still alive until its own local goes;
//   • initial values, then a store over a temporary: the store releases it,
//     and the scope end releases the rest;
//   • initial values that other locals also hold, then a store of one over
//     the other: nothing is freed while a local still holds it;
//   • a temporary in the list with the rest left out: the rest are null and
//     the scope end skips them.
#import <Stdio.xc>
i32 live = (i32)0;
class Thing : Object
    {
    i32 n;
    static Thing* make(i32 n) { Thing* t = new Thing(); t.n = n; live = live + (i32)1; return t; }
    void dealloc(void) { live = live - (i32)1; Stdio.printf("  gone %d\n", n); }
    }
class P : Object
    {
    static void firsts(void)
        {
        Thing* keep = Thing.make((i32)1);
        Thing* a[2] = { keep, Thing.make((i32)2) };
        Stdio.printf("  has %d %d keep %d\n", a[0].n, a[1].n, keep.n);
        }
    static void over(void)
        {
        Thing* a[2] = { Thing.make((i32)3), Thing.make((i32)4) };
        Thing* keep = Thing.make((i32)5);
        a[0] = keep;
        Stdio.printf("  has %d %d keep %d\n", a[0].n, a[1].n, keep.n);
        }
    static void lent(void)
        {
        Thing* own = Thing.make((i32)6);
        Thing* other = Thing.make((i32)7);
        Thing* a[2] = { own, other };
        a[0] = other;
        Stdio.printf("  own %d other %d has %d %d\n", own.n, other.n, a[0].n, a[1].n);
        }
    static void partial(void)
        {
        Thing* a[3] = { Thing.make((i32)8) };
        Stdio.printf("  has %d, rest %s\n", a[0].n, a[1] == (Thing*)0 && a[2] == (Thing*)0 ? "null" : "set");
        }
    }
i32 main(void)
    {
    Stdio.printf("firsts\n"); P.firsts(); Stdio.printf("live %d\n", live);
    Stdio.printf("over\n"); P.over(); Stdio.printf("live %d\n", live);
    Stdio.printf("lent\n"); P.lent(); Stdio.printf("live %d\n", live);
    Stdio.printf("partial\n"); P.partial(); Stdio.printf("live %d\n", live);
    return (i32)0;
    }
