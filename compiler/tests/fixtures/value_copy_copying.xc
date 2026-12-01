// value_copy_copying.xc — an implicit copy of a stack instance whose class
// implements Copying calls copy() and moves its result into the destination:
// `T c = a;`, `c = a;` (the old value of c torn down), `c = c`, a by-value
// parameter the body writes, a by-value return of a parameter and of a local
// whose address is taken, a copy of a global, a conditional arm and an
// instance held by value in another. The heap instance copy() made is freed
// without its dealloc, so each instance runs init() once and dealloc() once:
// the counts differ only by the global, and no instance is torn down twice.
#import "Stdio.xc"
#import "Copying.xc"

i32 inits;
i32 deallocs;
i32 copies;
i32 objs;

class Obj
    {
    i32 id;
    Obj* init(i32 n) { id = n; objs = objs + 1; return self; }
    void dealloc(void) { objs = objs - 1; }
    }

class Cell <Copying>
    {
    i32 v;
    Obj* o;
    void init(void) { inits = inits + 1; }
    void dealloc(void) { deallocs = deallocs + 1; }
    Cell* copy(void)
        {
        copies = copies + 1;
        Cell* c = new Cell();
        c.v = v * 10;
        c.o = o;
        return c;
        }
    }

class Holder
    {
    Cell cell;
    }

Cell g;

i32 written(Cell c) { c.v = c.v + 1; return c.v; }
Cell passBack(Cell c) { return c; }
Cell fromGlobal(void) { return g; }

// A local whose address is taken lives on the heap, and returning it returns a
// copy.
Cell promoted(void)
    {
    Cell y;
    Cell* p = &y;
    p.v = 4;
    return y;
    }

void show(string what)
    {
    Stdio.printf("%s: inits %d, deallocs %d, copies %d, objs %d\n", what, inits, deallocs, copies, objs);
    }

void scope(void)
    {
    Cell a;
    a.v = 1;
    a.o = new Obj().init(7);
    Cell c = a;
    c.v = c.v + 1;
    Stdio.printf("decl: a.v %d, c.v %d, same obj %d\n", a.v, c.v, a.o == c.o ? 1 : 0);
    Cell d;
    d.v = 3;
    d.o = new Obj().init(9);
    i32 before = deallocs;
    d = a;
    Stdio.printf("assign: d.v %d, old torn down %d, objs %d\n", d.v, deallocs - before, objs);
    d = d;
    Stdio.printf("self: d.v %d\n", d.v);
    Stdio.printf("param -> %d, a.v %d\n", written(a), a.v);
    Cell r = passBack(a);
    Stdio.printf("return param: r.v %d\n", r.v);
    g.v = 5;
    Cell q = fromGlobal();
    Stdio.printf("return global: q.v %d\n", q.v);
    Cell w = promoted();
    Stdio.printf("return promoted: w.v %d\n", w.v);
    Cell t = a.v > 0 ? a : d;
    Stdio.printf("arm: t.v %d\n", t.v);
    Holder h;
    h.cell = a;
    Stdio.printf("held: %d\n", h.cell.v);
    }

i32 main(void)
    {
    show("before");
    scope();
    show("after");
    return 0;
    }
