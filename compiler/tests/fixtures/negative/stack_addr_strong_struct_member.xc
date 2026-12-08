// An instance held by value inside a STRUCT has no count to forward to (a
// struct has none), so a strong pointer cannot hold its address (#604; #636
// stage 4 lets one hold an instance held inside a class).
// xtc: error "'&s.inner' cannot be held by a strong pointer: it is inside s, a struct, which has no count (an instance in a struct cannot be pointed at); copy the member out (P c = s.inner;), or allocate it with new"
class P : Object { i32 a; i32 b; }
struct S { i32 k; P inner; }
i32 main(void)
    {
    S s;
    s.inner.a = 2;
    P* r = &s.inner;
    return r.a;
    }
