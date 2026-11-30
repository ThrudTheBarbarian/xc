// A caught error is released when its catch arm ends, by any exit (#876):
// unused, used, rethrown to an outer catch, and taken by an untyped arm.
#import "Stdio.xc"
#import "Error.xc"
u32 gLive;
class Thing
    {
    void init(void) { gLive = gLive + 1; }
    void dealloc(void) { gLive = gLive - 1; }
    }
class E <Error>
    {
    String* m;
    Thing* t;
    String* message(void) { return m; }
    }
void boom(void) throws
    {
    E* x = new E();
    x.m = String.withCString("boom");
    x.t = new Thing();
    throw x;
    }
void middle(void) throws
    {
    try { boom(); }
    catch (E e) { Stdio.printf("middle caught %s, rethrowing\n", e.message().cString()); throw e; }
    }
i32 main(void)
    {
    try { middle(); }
    catch (E e) { Stdio.printf("outer caught %s live %d\n", e.message().cString(), (i32)gLive); }
    Stdio.printf("end live %d\n", (i32)gLive);
    try { boom(); } catch (e) { }
    Stdio.printf("untyped end live %d\n", (i32)gLive);
    return 0;
    }
