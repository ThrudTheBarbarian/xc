// An early `return nil;` from a method returning a class pointer, after a
// virtual call (#1046): nil lowered to a narrow Const that was returned as
// is, and x86-64 moved it by its own width, so the rest of the result
// register kept the pointer that was there before. Every line prints nil.
#import "Stdio.xc"
#import "Foundation.xc"
class Base { String* name; bool isGroup(void) { return false; } }
class Leaf : Base { String* domain; }
class Grp : Base { bool isGroup(void) { return true; } }
class Holder
    {
    Array<Base>* items;
    bool valid;
    void init(void) { items = new Array(); valid = true; }
    u32 count(void) { return (u32)items.count(); }
    Leaf* fullTernary(void)
        {
        if (!valid || count() != (u32)1) return nil;
        Base* a = items.get((u32)0);
        if (a.isGroup()) return nil;
        Leaf* m = (Leaf*)a;
        return m.domain == nil ? nil : m;
        }
    Leaf* fullIf(void)
        {
        if (!valid || count() != (u32)1) return nil;
        Base* a = items.get((u32)0);
        if (a.isGroup()) return nil;
        Leaf* m = (Leaf*)a;
        if (m.domain == nil) return nil;
        return m;
        }
    Leaf* ternaryOnly(void)
        {
        Leaf* m = (Leaf*)items.get((u32)0);
        return m.domain == nil ? nil : m;
        }
    }
i32 main(void)
    {
    Holder* two = new Holder(); Leaf* l1 = new Leaf(); l1.domain = String.withCString("x"); two.items.add(l1); two.items.add(new Leaf());
    Holder* grp = new Holder(); grp.items.add(new Grp());
    Holder* nod = new Holder(); nod.items.add(new Leaf());
    Stdio.printf("two/fullTernary  want nil: %s\n", two.fullTernary() == nil ? "nil" : "SET");
    Stdio.printf("two/fullIf       want nil: %s\n", two.fullIf() == nil ? "nil" : "SET");
    Stdio.printf("grp/fullTernary  want nil: %s\n", grp.fullTernary() == nil ? "nil" : "SET");
    Stdio.printf("grp/fullIf       want nil: %s\n", grp.fullIf() == nil ? "nil" : "SET");
    Stdio.printf("nod/fullIf       want nil: %s\n", nod.fullIf() == nil ? "nil" : "SET");
    Stdio.printf("nod/ternaryOnly  want nil: %s\n", nod.ternaryOnly() == nil ? "nil" : "SET");
    Stdio.printf("nod/fullTernary  want nil: %s\n", nod.fullTernary() == nil ? "nil" : "SET");
    return 0;
    }
