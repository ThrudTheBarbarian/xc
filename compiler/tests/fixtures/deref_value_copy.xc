// deref_value_copy.xc — #1532. `*p` of a class pointer is the instance p
// points to: initialising, assigning or passing a class value from it copies
// that instance field by field. It was lowered as a load through p, which
// read the object's first word (its class pointer) and copied from the
// address it held, so every field came out wrong. Each form is checked on
// every field, and the copy must not change when the original does.
#import "Stdio.xc"

class Trio
    {
    i32 a;
    i64 b;
    u8 c;
    }

i32 sum(Trio t) { return t.a + (i32)t.b + (i32)t.c; }

void show(String* what, Trio* t)
    {
    Stdio.printf("%s %d %lld %u\n", what.cString(), t.a, t.b, (u32)t.c);
    }

i32 main(void)
    {
    Trio* p = new Trio();
    p.a = (i32)-7;
    p.b = (i64)123456789012;
    p.c = (u8)200;

    Trio x = *p;
    show(String.withCString("init"), &x);

    // Declared from another copy, so it has a slot of its own that the
    // assignment copies into.
    Trio* other = new Trio();
    Trio y = *other;
    y = *p;
    show(String.withCString("assign"), &y);

    Stdio.printf("arg %d\n", sum(*p));

    // The copies are their own: changing the original leaves them alone.
    p.a = (i32)1;
    p.b = (i64)2;
    p.c = (u8)3;
    show(String.withCString("after"), &x);
    show(String.withCString("after"), &y);
    show(String.withCString("orig"), p);
    return 0;
    }
