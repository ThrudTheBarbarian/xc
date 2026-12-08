// licm_guarded_load.xc — a loop whose condition tests a pointer before it
// reads through it (`x != nil && i < x.count()`) must not read through a nil
// x: the read runs only after the test, so it may not be hoisted out of the
// loop (#1112). Each shape is called with nil and with a three-element array.
#import "Foundation.xc"
#import "Stdio.xc"
u32 ifCmp(Array* x) { u32 i = (u32)0; if (x != nil && i < (u32)x.count()) return (u32)1; return (u32)0; }
u32 ifCall(Array* x) { if (x != nil && x.isEmpty()) return (u32)1; return (u32)0; }
u32 loopCall(Array* x) { u32 n = (u32)0; while (x != nil && !x.isEmpty()) { n = n + (u32)1; break; } return n; }
u32 loopCmpVar(Array* x) { u32 n = (u32)0; u32 c = (u32)0; for (u32 i = (u32)0; x != nil && i < c; i = i + (u32)1) n = n + (u32)1; return n; }
u32 loopCmpCall(Array* x) { u32 n = (u32)0; for (u32 i = (u32)0; x != nil && i < (u32)x.count(); i = i + (u32)1) n = n + (u32)1; return n; }
u32 loopCmpCallNoCast(Array* x) { u32 n = (u32)0; for (u32 i = (u32)0; x != nil && i < x.count(); i = i + (u32)1) n = n + (u32)1; return n; }
u32 loopParen(Array* x) { u32 n = (u32)0; for (u32 i = (u32)0; (x != nil) && (i < (u32)x.count()); i = i + (u32)1) n = n + (u32)1; return n; }
u32 whileCmpCall(Array* x) { u32 n = (u32)0; u32 i = (u32)0; while (x != nil && i < (u32)x.count()) { n = n + (u32)2; i = i + (u32)1; } return n; }
// The guard as an early exit inside the body: the read after it is not run on
// the trip that leaves.
u32 loopBreakGuard(Array* x) { u32 n = (u32)0; for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1) { if (x == nil) break; n = n + (u32)x.count(); } return n; }
u32 loopReturnGuard(Array* x) { u32 n = (u32)0; for (u32 i = (u32)0; i < (u32)8; i = i + (u32)1) { if (x == nil) return (u32)99; n = n + (u32)x.count(); } return n; }
bool boolVar(Array* x) { u32 i = (u32)0; return x != nil && i < (u32)x.count(); }
void show(string label, Array* x)
{
    Stdio.printf("%s: %u %u %u %u %u %u %u %u %u %u %d\n", label, ifCmp(x), ifCall(x), loopCall(x), loopCmpVar(x),
                 loopCmpCall(x), loopCmpCallNoCast(x), loopParen(x), whileCmpCall(x), loopBreakGuard(x),
                 loopReturnGuard(x), (i32)boolVar(x));
}
i32 main(void)
{
    show("nil", (Array*)0);
    Array* a = new Array();
    a.add((Object*)String.withCString("a"));
    a.add((Object*)String.withCString("b"));
    a.add((Object*)String.withCString("c"));
    show("three", a);
    return (i32)0;
}
