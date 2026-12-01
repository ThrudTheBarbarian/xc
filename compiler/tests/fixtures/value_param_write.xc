// value_param_write.xc — a class instance taken by value is the callee's own
// copy, whatever the body does to it: a field store, a compound assignment,
// `++`, a method that writes a field, a store through the address of a field,
// an element of an array field, a store in a function with a `goto`, one from
// a block, and one through a pointer parameter given the address of a local
// copy (the parameter itself is not a reference, #892). The caller's
// instance is unchanged after each call, and the objects its fields refer to
// are neither leaked nor freed early: a field replaced in the callee drops
// only the callee's reference. A parameter that is only read, through fields
// and a method that only reads, makes no copy: no instance is torn down. One
// that is written is set up and torn down as a local copy is.
#import "Stdio.xc"

i32 objs;
i32 counted;

class Obj
    {
    i32 id;
    Obj* init(i32 n) { id = n; objs = objs + 1; return self; }
    void dealloc(void) { objs = objs - 1; }
    }

class Box
    {
    u32 n;
    u32 arr[4];
    Obj* o;
    void init(void) { n = 1; }
    void bump(void) { n = n + 10; }
    }

// Counts the instances set up and torn down: a copy is torn down too.
class Counted
    {
    i32 v;
    void init(void) { counted = counted + 1; }
    void dealloc(void) { counted = counted - 1; }
    i32 get(void) { i32 w = v; return w + 1; }
    }

i32 readsOnly(Counted c) { return c.get() + c.v; }

// A parameter the body writes is a copy, set up and torn down as a local copy
// (`Counted c = a;`) is: no init() runs, and its dealloc() does, so both move
// the count by the same amount.
i32 writesCounted(Counted c) { c.v = 5; return c.v; }
i32 localCounted(Counted a) { Counted c = a; c.v = 5; return c.v; }

void viaPointer(Box* p) { p.n = 9; }
u32 handedOn(Box b) { Box c = b; viaPointer(&c); return c.n; }

u32 store(Box b) { b.n = 5; return b.n; }
u32 compound(Box b) { b.n += 3; b.n *= 2; return b.n; }
u32 increment(Box b) { b.n++; ++b.n; return b.n; }
u32 method(Box b) { b.bump(); return b.n; }
u32 element(Box b) { b.arr[2] = 9; return b.arr[2]; }

u32 address(Box b)
    {
    u32* p = &b.n;
    *p = 77;
    return b.n;
    }

u32 jumps(Box b)
    {
    u32 i = 0;
again:
    b.n = b.n + 5;
    i++;
    if (i < 2)
        goto again;
    return b.n;
    }

u32 inBlock(Box b)
    {
    auto f = block void(void) { b.n = 42; };
    f();
    return b.n;
    }

// The field is replaced in the copy: the caller's object stays, the new one
// goes with the copy.
i32 replace(Box b)
    {
    b.o = new Obj().init(2);
    return b.o.id;
    }

// Passed on by value: each level has its own copy.
u32 nested(Box b, u32 depth)
    {
    b.n = b.n + 100;
    if (depth > 0)
        nested(b, depth - 1);
    return b.n;
    }

// Read only: the copy reads as the caller's instance.
u32 reads(Box b) { return b.n + b.arr[2]; }

i32 main(void)
    {
    Box a;
    a.o = new Obj().init(1);
    Stdio.printf("store -> %u, a.n %u\n", store(a), a.n);
    Stdio.printf("compound -> %u, a.n %u\n", compound(a), a.n);
    Stdio.printf("increment -> %u, a.n %u\n", increment(a), a.n);
    Stdio.printf("method -> %u, a.n %u\n", method(a), a.n);
    Stdio.printf("element -> %u, a.arr[2] %u\n", element(a), a.arr[2]);
    Stdio.printf("address -> %u, a.n %u\n", address(a), a.n);
    Stdio.printf("jumps -> %u, a.n %u\n", jumps(a), a.n);
    Stdio.printf("inBlock -> %u, a.n %u\n", inBlock(a), a.n);
    Stdio.printf("replace -> %d, a.o %d, objs %d\n", replace(a), a.o.id, objs);
    Stdio.printf("nested -> %u, a.n %u\n", nested(a, 3), a.n);
    a.arr[2] = 3;
    Stdio.printf("reads -> %u\n", reads(a));
    Stdio.printf("handedOn -> %u, a.n %u\n", handedOn(a), a.n);
        {
        Counted k;
        k.v = 4;
        Stdio.printf("readsOnly -> %d, counted %d\n", readsOnly(k), counted);
        }
    Stdio.printf("counted after %d\n", counted);
        {
        Counted k;
        i32 before = counted;
        writesCounted(k);
        i32 viaParam = counted - before;
        before = counted;
        localCounted(k);
        Stdio.printf("written parameter %d, local copy %d\n", viaParam, counted - before);
        }
    return 0;
    }
