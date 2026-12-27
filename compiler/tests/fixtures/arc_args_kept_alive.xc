// arc_args_kept_alive.xc — an argument or receiver read straight from a
// field, a global or an array element stays alive through the call even when
// the callee lets go of that field (#2001). Parameters are borrowed, so the
// caller holds such an argument until the end of the statement. Each case
// prints the argument's value after the callee dropped its holder; the value
// must still be there, and every object is freed once (the live count ends
// at 0).
#import "Stdio.xc"
#import "Array.xc"

i32 live = (i32)0;
Leaf* gLeaf = (Leaf*)0;

class Leaf
    {
    i32 n;
    weak:Holder* up;
    static Leaf* make(i32 n) { Leaf* l = new Leaf(); l.n = n; live = live + (i32)1; return l; }
    void dealloc(void) { live = live - (i32)1; Stdio.printf("  freed %d\n", n); n = (i32)-1; }
    void leaves(void) { up.leaf = (Leaf*)0; Stdio.printf("its own holder let go of it: %d\n", n); }
    }

class Holder
    {
    Leaf* leaf;
    Leaf* pair[2];
    void put(Leaf* a, Leaf* b) { leaf = a; Stdio.printf("a field, replaced in the callee: %d\n", b.n); }
    static void sput(Holder* h, Leaf* b) { h.leaf = Leaf.make((i32)9); Stdio.printf("a field, through a static call: %d\n", b.n); }
    void drop(void) { leaf = (Leaf*)0; }
    void deep(Leaf* x) { drop(); Stdio.printf("let go of two calls down: %d\n", x.n); }
    void nested(Leaf* x, i32 k) { if (k > (i32)0) { nested(x, k - (i32)1); return; } leaf = (Leaf*)0; Stdio.printf("handed on once more: %d\n", x.n); }
    void element(Leaf* x) { pair[1] = (Leaf*)0; Stdio.printf("an element, cleared in the callee: %d\n", x.n); }
    void passed(Array<Leaf>* a, Leaf* x) { a.removeAt((u32)0); Stdio.printf("an element of a list: %d\n", x.n); }
    void fromGlobal(Leaf* x) { gLeaf = (Leaf*)0; Stdio.printf("a global, cleared in the callee: %d\n", x.n); }
    void outParam(Leaf** p, Leaf* x) { *p = (Leaf*)0; Stdio.printf("a local cleared through its address: %d\n", x.n); }
    void own(void) { leaf = Leaf.make(leaf == (Leaf*)0 ? (i32)1 : leaf.n + (i32)1); leaf.up = self; }
    }

i32 main(void)
    {
    Holder* h = new Holder();
    h.leaf = Leaf.make((i32)1);
    Leaf* two = Leaf.make((i32)2);
    h.put(two, h.leaf);
    two = (Leaf*)0;
    h.leaf = Leaf.make((i32)3);
    Holder.sput(h, h.leaf);
    h.leaf = Leaf.make((i32)4);
    h.deep(h.leaf);
    h.leaf = Leaf.make((i32)5);
    h.nested(h.leaf, (i32)2);
    h.pair[1] = Leaf.make((i32)6);
    h.element(h.pair[1]);
    Array<Leaf>* a = new Array();
    a.add(Leaf.make((i32)7));
    h.passed(a, (Leaf*)a.get((u32)0));
    gLeaf = Leaf.make((i32)8);
    h.fromGlobal(gLeaf);
    Leaf* mine = Leaf.make((i32)10);
    h.outParam(&mine, mine);
    h.own();
    h.leaf.leaves();
    h = (Holder*)0;
    a = nil;
    Stdio.printf("live %d\n", live);
    return (i32)0;
    }
