// try_cond_arm_release.xc — a raise releases only the temporaries made on
// the path that reached it (#2016). A `?:` whose else arm throws released the
// then arm's result, which that pass never made: in a loop, the object the
// then arm made on an earlier pass, released a second time. Each object made
// here is kept in an array as well, so a stray release shows as a `dealloc`
// line before `clearing`; `live` counts what is left at the end.
#import "Foundation.xc"
#import "Error.xc"

class Boom <Error> { String* message(void) { return String.withCString("boom"); } }

u32 gLive;

class Res
    {
    u32 id;
    void dealloc(void) { gLive = gLive - (u32)1; Stdio.printf("dealloc %lu\n", id); }
    }

class Maker
    {
    u32 next;
    void init(u32 base) { next = base; }
    Res* make(bool fail) throws
        {
        if (fail) throw new Boom();
        Res* r = new Res();
        gLive = gLive + (u32)1;
        next = next + (u32)1;
        r.id = next;
        return r;
        }
    }

i32 main(void)
    {
    Array* keep = new Array();
    Maker* a = new Maker((u32)0);
    Maker* b = new Maker((u32)100);
    Maker* c = new Maker((u32)200);
    // The else arm throws on odd passes; the then arm made an object on the
    // pass before.
    for (u32 i in 0..4)
        {
        try { Res* x = (i % (u32)2 == (u32)0) ? b.make(false) : a.make(true); keep.add(x); }
        catch (Boom e) { Stdio.printf("else arm: caught %lu\n", i); }
        }
    // Nested: the innermost else arm throws; the two arms before it made
    // objects on earlier passes.
    for (u32 i in 0..6)
        {
        try
            {
            Res* x = (i % (u32)3 == (u32)0) ? b.make(false) : ((i % (u32)3 == (u32)1) ? c.make(false) : a.make(true));
            keep.add(x);
            }
        catch (Boom e) { Stdio.printf("nested: caught %lu\n", i); }
        }
    // The then arm throws: nothing before it at its depth.
    for (u32 i in 0..4)
        {
        try { Res* x = (i % (u32)2 == (u32)1) ? a.make(true) : c.make(false); keep.add(x); }
        catch (Boom e) { Stdio.printf("then arm: caught %lu\n", i); }
        }
    // A short-circuit operand that made an object, then a throwing call.
    for (u32 i in 0..4)
        {
        try
            {
            Res* y = b.make(false);
            keep.add(y);
            bool r = ((i % (u32)2 == (u32)0) && y.id > (u32)0) | (a.make(i % (u32)2 == (u32)1).id > (u32)0);
            if (r) Stdio.printf("and: %lu\n", i);
            }
        catch (Boom e) { Stdio.printf("and: caught %lu\n", i); }
        }
    Stdio.printf("clearing, live %lu\n", gLive);
    keep.removeAll();
    Stdio.printf("live %lu\n", gLive);
    return 0;
    }
