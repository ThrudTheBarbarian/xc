// An instance held inside a by-value PARAMETER cannot be pointed at: the
// parameter cannot move to the heap, so there is no count to forward to
// (#604; #636 stage 4).
// xtc: error "'&o.inner' cannot be held by a strong pointer: it is inside the parameter o, which holds its instance by value and cannot move to the heap; copy the member out (P c = o.inner;), or allocate it with new"
class P : Object { i32 a; }
class Outer : Object { i32 k; P inner; }
i32 peek(Outer o)
    {
    P* r = &o.inner;
    return r.a;
    }
i32 main(void)
    {
    Outer* o = new Outer();
    return peek(*o);
    }
