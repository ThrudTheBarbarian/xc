// instance_ref_addr.xc — a reference to an instance held by value is spelled
// `&b` (#892). The implicit form, `Box* q = b;`, is refused; `&b` of a local
// moves it to the heap, so the pointer is a counted reference like any other,
// and `&g` of a global instance has an immortal count. Each line prints the
// Box and Obj instances alive, so an early free and a leak both show: a
// pointer local in an inner block, an assignment to an existing pointer, a
// Box* parameter that keeps what it is given, a function returning `&l`, a
// field and an array element, a global pointer that outlives the block, a
// global instance, and a by-value parameter copied into a local first.
#import "Stdio.xc"

i32 boxes;
i32 objs;

class Obj
    {
    u32 v;
    void init(u32 x) { v = x; objs = objs + 1; }
    void dealloc(void) { objs = objs - 1; }
    }

class Box
    {
    Obj* o;
    void init(void) { o = new Obj(7); boxes = boxes + 1; }
    void dealloc(void) { boxes = boxes - 1; }
    }

class Holder
    {
    Box* p;
    }

Box shared;
Box* kept;
Holder* holder;

void show(string at)
    {
    Stdio.printf("%s: boxes %d objs %d\n", at, boxes, objs);
    }

u32 readP(Box* p)
    {
    return p.o.v;
    }

void keep(Box* p)
    {
    holder.p = p;
    }

Box* make(void)
    {
    Box l;
    l.o.v = 11;
    return &l;
    }

u32 viaParam(Box v)
    {
    Box c = v;
    Box* q = &c;
    return q.o.v;
    }

void locals(void)
    {
    Box b;
    {
        Box* q = &b;
        Stdio.printf("q.o.v %u\n", q.o.v);
    }
    Stdio.printf("b.o.v %u\n", b.o.v);
    Box* r;
    r = &b;
    r.o.v = 8;
    Stdio.printf("b.o.v %u readP %u\n", b.o.v, readP(&b));
    show("locals");
    }

void stores(void)
    {
    Box b;
    b.o.v = 9;
    Box* arr[2];
    arr[0] = &b;
    holder.p = &b;
    keep(&b);
    Stdio.printf("arr %u holder %u\n", arr[0].o.v, holder.p.o.v);
    show("stores");
    }

void escapes(void)
    {
    Box b;
    b.o.v = 12;
    kept = &b;
    show("escapes");
    }

i32 main(void)
{
    holder = new Holder();
    show("start");
    locals();
    show("after locals");
    stores();
    show("after stores (holder keeps one)");
    holder.p = (Box*)0;
    show("holder cleared");
    Box* m = make();
    Stdio.printf("make %u\n", m.o.v);
    show("made");
    m = (Box*)0;
    show("made released");
    escapes();
    Stdio.printf("kept %u\n", kept.o.v);
    show("after escapes (kept holds one)");
    kept = (Box*)0;
    show("kept cleared");
    Box* g = &shared;
    g.o.v = 13;
    Stdio.printf("shared %u\n", shared.o.v);
    g = (Box*)0;
    Stdio.printf("shared %u\n", shared.o.v);
    show("end");
    // The copy in viaParam runs no init() and runs dealloc(), so only the
    // Obj count says it let go of what it retained.
    Box v;
    v.o.v = 14;
    Stdio.printf("objs %d\n", objs);
    Stdio.printf("viaParam %u\n", viaParam(v));
    Stdio.printf("objs %d\n", objs);
    return 0;
}
