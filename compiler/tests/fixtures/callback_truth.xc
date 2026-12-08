// A callback's truth, and a pointer's, as an operand of && and || and in a
// Bool (#1123): each was the low byte of the receiver's address, so on
// wasm32, where most addresses end in a zero byte, `p != null && cb` was
// false with both true. Each shape set, unset, on either side.
#use Stdio
i32 gHits;
class Ctl : Object
    {
    void hit(Box* b)
        {
        gHits = gHits + (i32)1;
        }
    }
class Box : Object
    {
    Box* other;
    callback onHit void(Box* b);
    void check(string what)
        {
        i32 n = (i32)0;
        if (other != (Box*)0 && onHit)
            n = n + (i32)1;
        if (onHit && other != (Box*)0)
            n = n + (i32)2;
        if (onHit || other != (Box*)0)
            n = n + (i32)4;
        if (!onHit)
            n = n + (i32)8;
        bool b = onHit;
        if (b)
            n = n + (i32)16;
        Object* o = other;
        bool ob = o;
        if (ob && o != (Object*)0)
            n = n + (i32)32;
        Stdio.printf("%s: %d\n", what, n);
        }
    }
Ctl* gCtl;
i32 main(void)
    {
    gCtl = new Ctl();
    Box* a = new Box();
    Box* b = new Box();
    b.check("neither");
    b.other = a;
    b.check("other only");
    b.onHit = &gCtl.hit;
    b.check("both");
    b.other = (Box*)0;
    b.check("callback only");
    b.other = a;
    if (b.other != (Box*)0 && b.onHit)
        b.onHit(b);
    Stdio.printf("hits %d\n", gHits);
    return 0;
    }
