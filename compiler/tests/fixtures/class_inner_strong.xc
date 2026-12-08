// class_inner_strong.xc — a strong pointer may hold an instance held by value
// inside another (#636, stage 4): its forward header counts the object it is
// in. A weak pointer to one is cleared when its owner goes. From a heap object (`&o.inner`, nested `&o.mid.deep`), from self
// (`&inner` inside a method), from a local stack instance (which moves to
// the heap, as `&q` does) and from a global instance (an immortal count). The
// owner lives while any such pointer does, and is freed, once, when the last
// one goes.
#import "Stdio.xc"
u32 freed = 0;
class Inner : Object { u32 v; }
class Mid : Object { u32 m; Inner deep; }
class Outer : Object
    {
    u32 a;
    Inner inner;
    Mid mid;
    Inner* own(void) { Inner* p = &inner; return p; }
    void dealloc(void) { freed = freed + (u32)1; }
    }
Outer gOuter;
u32 viaLocal(void)
    {
    Outer loc;
    loc.inner.v = (u32)5;
    Inner* s = &loc.inner;
    return s.v;
    }
i32 main(void)
    {
    Outer* o = new Outer();
    o.inner.v = (u32)7;
    o.mid.deep.v = (u32)8;
    Inner* p = &o.inner;
    Inner* q = &o.mid.deep;
    o = nil;
    Stdio.printf("heap: freed %u, %u %u\n", freed, p.v, q.v);
    p = nil;
    Stdio.printf("one left: freed %u\n", freed);
    q = nil;
    Stdio.printf("none left: freed %u\n", freed);
    Outer* o2 = new Outer();
    o2.inner.v = (u32)9;
    Inner* r = o2.own();
    o2 = nil;
    Stdio.printf("self: freed %u, %u\n", freed, r.v);
    r = nil;
    Stdio.printf("self dropped: freed %u\n", freed);
    Stdio.printf("local: %u, freed %u\n", viaLocal(), freed);
    Outer* o3 = new Outer();
    weak: Inner* w = &o3.inner;
    Stdio.printf("weak: set %d\n", (i32)(w != nil ? 1 : 0));
    o3 = nil;
    Stdio.printf("weak: cleared %d, freed %u\n", (i32)(w == nil ? 1 : 0), freed);
    gOuter.inner.v = (u32)4;
    Inner* g = &gOuter.inner;
    Stdio.printf("global: %u\n", g.v);
    return 0;
    }
