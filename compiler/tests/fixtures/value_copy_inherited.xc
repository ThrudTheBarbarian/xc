// value_copy_inherited.xc — copy() inherited from an ancestor that implements
// Copying builds the ancestor. An implicit copy of the subclass moves the
// ancestor's fields out of that copy and copies the fields the subclass adds
// (a scalar and an object) from the source, retaining the object. The vtable
// stays the subclass's, so a virtual call on the copy reaches the subclass.
#import "Stdio.xc"
#import "Copying.xc"

i32 inits;
i32 deallocs;
i32 objs;

class Obj
    {
    i32 id;
    Obj* init(i32 n) { id = n; objs = objs + 1; return self; }
    void dealloc(void) { objs = objs - 1; }
    }

class Base <Copying>
    {
    i32 v;
    Obj* bo;
    void init(void) { inits = inits + 1; }
    void dealloc(void) { deallocs = deallocs + 1; }
    i32 kind(void) { return 1; }
    Base* copy(void)
        {
        Base* c = new Base();
        c.v = v + 100;
        c.bo = bo;
        return c;
        }
    }

class Derived : Base
    {
    i32 w;
    Obj* dobj;
    i32 kind(void) { return 2; }
    }

void scope(void)
    {
    Derived a;
    a.v = 1;
    a.w = 2;
    a.bo = new Obj().init(1);
    a.dobj = new Obj().init(2);
    Derived c = a;
    c.w = 20;
    Stdio.printf("c.v %d, c.w %d, a.w %d, kind %d\n", c.v, c.w, a.w, c.kind());
    Stdio.printf("shared: bo %d, dobj %d\n", a.bo == c.bo ? 1 : 0, a.dobj == c.dobj ? 1 : 0);
    Derived d;
    d = c;
    Stdio.printf("d.v %d, d.w %d\n", d.v, d.w);
    }

i32 main(void)
    {
    scope();
    Stdio.printf("inits %d, deallocs %d, objs %d\n", inits, deallocs, objs);
    return 0;
    }
