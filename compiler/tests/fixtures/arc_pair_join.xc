// arc_pair_join.xc — a conditional expression whose one arm is a call's result
// and whose other arm is a local object frees the local on both paths (#2019).
// At -O2 the optimiser took the else arm's retain and the join's release for a
// pair and removed both, but the join is reached from the then arm too, where
// that release was the local's last: one object leaked per call.
#import "Foundation.xc"

i32 gGone;

class Thing
    {
    i32 n;
    void dealloc(void) { gGone = gGone + (i32)1; }
    static Thing* make(void) { Thing* t = new Thing(); t.n = (i32)1; return t; }
    // self, or a new object when n is large.
    Thing* me(void) { if (n > (i32)5) return Thing.make(); return self; }
    Thing* other(void) { return Thing.make(); }
    }

Thing* selfOrLocal(void)  { Thing* t = Thing.make(); return t != nil ? t.me() : t; }
Thing* newOrLocal(void)   { Thing* t = Thing.make(); return t != nil ? t.other() : t; }
Thing* selfOrNil(void)    { Thing* t = Thing.make(); return t != nil ? t.me() : nil; }
Thing* newOrParam(Thing* t) { return t != nil ? t.other() : t; }
Thing* assigned(void)     { Thing* t = Thing.make(); Thing* r = t != nil ? t.other() : t; return r; }
Thing* elseTaken(void)    { Thing* t = Thing.make(); return t == nil ? t.other() : t; }
Thing* inIf(bool c)
    {
    Thing* t = Thing.make();
    Thing* r = (Thing*)0;
    if (c) r = c ? t.other() : t;
    else r = t;
    return r;
    }

void say(string s, i32 made)
    {
    Stdio.printf("%s: %d of %d freed\n", s, gGone, made);
    gGone = (i32)0;
    }

i32 main(void)
    {
    for (i32 i = 0; i < 10; i++) { Thing* h = selfOrLocal(); }
    say("c ? t.me() : t", (i32)10);
    for (i32 i = 0; i < 10; i++) { Thing* h = newOrLocal(); }
    say("c ? t.other() : t", (i32)20);
    for (i32 i = 0; i < 10; i++) { Thing* h = selfOrNil(); }
    say("c ? t.me() : nil", (i32)10);
    for (i32 i = 0; i < 10; i++) { Thing* p = Thing.make(); Thing* h = newOrParam(p); }
    say("c ? p.other() : p", (i32)20);
    for (i32 i = 0; i < 10; i++) { Thing* h = assigned(); }
    say("r = c ? t.other() : t", (i32)20);
    for (i32 i = 0; i < 10; i++) { Thing* h = elseTaken(); }
    say("the else arm taken", (i32)10);
    for (i32 i = 0; i < 10; i++) { Thing* h = inIf(i % 2 == 0); }
    say("inside an if", (i32)15);
    return 0;
    }
