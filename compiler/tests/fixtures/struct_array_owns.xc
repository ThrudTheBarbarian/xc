// struct_array_owns.xc — #1658. A struct's array of class pointers owns its
// elements one by one, as a plain class-pointer field does: a store retains
// the new value and releases the old, a copy of the struct retains them, and
// the struct's scope exit or overwrite releases them. Arrays of structs that
// hold such arrays, and a weak array field (registered and zeroed), too. The
// dealloc counts check that nothing leaks and nothing is released twice.
#import "Stdio.xc"
i32 deallocs;
class T { i32 id; void dealloc(void) { deallocs = deallocs + 1; } }
struct Pair { i32 n; T* objs[2]; }
struct Outer { Pair ps[2]; }
struct Watch { weak:T* seen[2]; }
T* mk(i32 id) { T* t = new T(); t.id = id; return t; }
Pair make(i32 a, i32 b) { Pair p; p.n = 2; p.objs[0] = mk(a); p.objs[1] = mk(b); return p; }
i32 sum(Pair p) { return p.objs[0].id + p.objs[1].id; }
i32 main(void)
    {
    deallocs = 0;
    if (true)
        {
        Pair a; a.objs[0] = mk(1); a.objs[1] = mk(2);
        Pair b;
        b = a;
        a.objs[0] = nil; a.objs[1] = nil;
        Stdio.printf("copy %d %d deallocs %d\n", b.objs[0].id, b.objs[1].id, deallocs);
        b.objs[0] = mk(3);
        Stdio.printf("replace %d deallocs %d\n", b.objs[0].id, deallocs);
        Stdio.printf("by value %d deallocs %d\n", sum(b), deallocs);
        }
    Stdio.printf("after %d\n", deallocs);
    deallocs = 0;
    if (true)
        {
        Pair c = make(4, 5);
        c = make(6, 7);
        Stdio.printf("overwrite %d %d deallocs %d\n", c.objs[0].id, c.objs[1].id, deallocs);
        }
    Stdio.printf("overwrite after %d\n", deallocs);
    deallocs = 0;
    if (true)
        {
        Outer o; o.ps[0].objs[0] = mk(8); o.ps[1].objs[1] = mk(9);
        Outer q;
        q = o;
        o.ps[0].objs[0] = nil;
        Stdio.printf("nested %d %d deallocs %d\n", q.ps[0].objs[0].id, q.ps[1].objs[1].id, deallocs);
        }
    Stdio.printf("nested after %d\n", deallocs);
    deallocs = 0;
    T* keep = mk(10);
    if (true)
        {
        Watch w; w.seen[0] = keep; w.seen[1] = nil;
        Stdio.printf("weak %d nil %d\n", w.seen[0].id, w.seen[1] == nil);
        keep = nil;
        Stdio.printf("weak zeroed %d deallocs %d\n", w.seen[0] == nil, deallocs);
        }
    Stdio.printf("weak after %d\n", deallocs);
    return 0;
    }
