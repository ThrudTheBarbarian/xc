// arc_outparam_store.xc — a store through a pointer to an object pointer,
// `T** out; out[0] = x;`, makes the slot a strong reference (#2012): the
// value is retained unless it is a +1 producer, and what the slot held before
// is released. The out-parameter hands back a factory result, a local, a new
// object held in a local, a field and a parameter; each must still be there
// after the callee returns and a burst of other allocations. A second store
// through the same slot releases the first value, and `out[1]` on a local
// array reached through a pointer behaves the same. The live count ends at 0.
#import "Stdio.xc"

i32 live = (i32)0;

class Thing
    {
    i32 n;
    static Thing* make(i32 n) { Thing* t = new Thing(); t.n = n; live = live + (i32)1; return t; }
    void dealloc(void) { live = live - (i32)1; if (n > (i32)0) Stdio.printf("  freed %d\n", n); n = (i32)-1; }
    }

class Box
    {
    Thing* held;
    void give(Thing** out) { out[0] = held; }
    }

void fromFactory(Thing** out) { out[0] = Thing.make((i32)1); }
void fromLocal(Thing** out) { Thing* t = Thing.make((i32)2); out[0] = t; }
void fromNew(Thing** out) { Thing* t = new Thing(); t.n = (i32)3; live = live + (i32)1; out[0] = t; }
void fromParam(Thing** out, Thing* p) { out[0] = p; }
void twice(Thing** out) { out[0] = Thing.make((i32)6); out[0] = Thing.make((i32)7); }
void second(Thing** out) { Thing* t = Thing.make((i32)8); out[1] = t; }

void churn(void)
    {
    for (i32 i = (i32)0; i < (i32)200; i = i + (i32)1)
        {
        Thing* t = Thing.make((i32)1000 + i);
        t.n = (i32)0;
        }
    }

void run(void)
    {
    Thing* a = (Thing*)0;
    Thing* b = (Thing*)0;
    Thing* c = (Thing*)0;
    Thing* d = (Thing*)0;
    Thing* e = (Thing*)0;
    Thing* f = (Thing*)0;
    Thing* pair[2];
    fromFactory(&a);
    fromLocal(&b);
    fromNew(&c);
    Box* box = new Box();
    box.held = Thing.make((i32)4);
    box.give(&d);
    box = (Box*)0;
    Thing* p = Thing.make((i32)5);
    fromParam(&e, p);
    p = (Thing*)0;
    twice(&f);
    second(&pair[0]);
    churn();
    Stdio.printf("%d %d %d %d %d %d %d\n", a.n, b.n, c.n, d.n, e.n, f.n, pair[1].n);
    }

i32 main(void)
    {
    run();
    Stdio.printf("live %d\n", live);
    return (i32)0;
    }
