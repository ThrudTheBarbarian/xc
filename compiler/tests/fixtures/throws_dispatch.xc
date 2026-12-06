// A `throws` method reached through a vtable or a protocol raises as a direct
// call does (#1045): an override called through a base pointer, the base's own
// method through its pointer, an implicit-self call (which dispatches), a
// protocol receiver, and a direct call on a class whose methods have slots
// because it conforms. Each reaches its catch; each success path returns its
// value; a string held across the call is released either way.
#import "Stdio.xc"
#import "Error.xc"
class E <Error>
    {
    String* m;
    void init(String* s) { m = s; }
    String* message(void) { return m; }
    }
protocol P { i32 f(bool fail) throws; }
class Base <P>
    {
    i32 f(bool fail) throws
        {
        if (fail) throw new E(String.withCString("base"));
        return (i32)1;
        }
    // An implicit-self call: dispatches to the receiver's override.
    i32 viaSelf(bool fail) throws
        {
        return f(fail) + (i32)100;
        }
    }
class Derived : Base
    {
    i32 f(bool fail) throws
        {
        if (fail) throw new E(String.withCString("derived"));
        return (i32)2;
        }
    }
void show(String* what, Base* b, bool fail)
    {
    try { i32 r = b.f(fail); Stdio.printf("%s: returned %d\n", what.cString(), r); }
    catch (e) { Stdio.printf("%s: thrown (%s)\n", what.cString(), ((E*)e).message().cString()); }
    }
void showSelf(String* what, Base* b, bool fail)
    {
    try { i32 r = b.viaSelf(fail); Stdio.printf("%s: returned %d\n", what.cString(), r); }
    catch (e) { Stdio.printf("%s: thrown (%s)\n", what.cString(), ((E*)e).message().cString()); }
    }
void showProto(String* what, P* p, bool fail)
    {
    try { i32 r = p.f(fail); Stdio.printf("%s: returned %d\n", what.cString(), r); }
    catch (e) { Stdio.printf("%s: thrown (%s)\n", what.cString(), ((E*)e).message().cString()); }
    }
// A raising method that is the caller's own `throws`: the error passes on.
i32 relay(Base* b) throws
    {
    return b.f(true);
    }
i32 main(void)
    {
    Base* b = new Base();
    Base* d = new Derived();
    for (u32 k in 0..2)
        {
        bool fail = k == (u32)0;
        show(String.withCString("Base via Base*"), b, fail);
        show(String.withCString("Derived via Base*"), d, fail);
        showSelf(String.withCString("implicit self, Base"), b, fail);
        showSelf(String.withCString("implicit self, Derived"), d, fail);
        showProto(String.withCString("Base via P*"), b, fail);
        showProto(String.withCString("Derived via P*"), d, fail);
        Derived* dd = new Derived();
        try { i32 r = dd.f(fail); Stdio.printf("Derived direct: returned %d\n", r); }
        catch (e) { Stdio.printf("Derived direct: thrown (%s)\n", ((E*)e).message().cString()); }
        }
    try { i32 r = relay(d); Stdio.printf("relay: returned %d\n", r); }
    catch (e) { Stdio.printf("relay: thrown (%s)\n", ((E*)e).message().cString()); }
    return 0;
    }
