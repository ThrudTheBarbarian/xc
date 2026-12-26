// try_assign_keeps.xc — a local assigned inside a `try` block keeps its latest
// value in the `catch` and after it when the block throws (#1948). The handler
// used to start from the values the locals had before the block, so a number
// went back to its old value, and an object went back to the one the
// assignment had already released: a use after free, a second release at the
// end of the scope, and a leak of the new one.
//
//   T1  a number assigned before the throw: its new value in the catch and after
//   T2  assigned after the throwing call: never assigned, the old value
//   T3  an object: the new one in the catch and after; each Box freed once
//   T4  nested: the inner catch rethrows, the outer sees the inner body's value
//   T5  in a loop: the value from the iteration that threw
//   T6  no throw: the body's value, as before
#import "Stdio.xc"
#import "Error.xc"

class Bad <Error>
    {
    i32 code;
    String* message(void) { return (String*)0; }
    void init(i32 c) { code = c; }
    }

i32 gFreed;

class Box
    {
    i32 n;
    static Box* with(i32 n) { Box* b = new Box(); b.n = n; return b; }
    void dealloc(void) { gFreed = gFreed + (i32)1; }
    }

void bad(i32 c) throws { if (c >= (i32)0) throw new Bad(c); }

i32 t1(void)
    {
    i32 v = (i32)1;
    i32 inCatch = (i32)0;
    try
        {
        v = (i32)2;
        bad((i32)1);
        v = (i32)3;
        }
    catch (Bad e)
        {
        inCatch = v;
        }
    Stdio.printf("T1 catch %d after %d\n", inCatch, v);
    return v;
    }

void t2(void)
    {
    i32 v = (i32)1;
    try
        {
        bad((i32)1);
        v = (i32)2;
        }
    catch (Bad e)
        {
        }
    Stdio.printf("T2 %d\n", v);
    }

void t3(void)
    {
    Box* v = Box.with((i32)1);
    i32 inCatch = (i32)0;
    try
        {
        v = Box.with((i32)2);
        bad((i32)1);
        }
    catch (Bad e)
        {
        inCatch = v.n;
        }
    Stdio.printf("T3 catch %d after %d freed %d\n", inCatch, v.n, gFreed);
    }

void t4(void)
    {
    i32 v = (i32)1;
    try
        {
        try
            {
            v = (i32)2;
            bad((i32)1);
            }
        catch (Bad e)
            {
            v = v + (i32)10;
            bad((i32)2);
            }
        }
    catch (Bad e)
        {
        Stdio.printf("T4 outer catch %d (code %d)\n", v, e.code);
        }
    }

void t5(void)
    {
    i32 last = (i32)0;
    try
        {
        for (i32 i = (i32)0; i < (i32)10; i++)
            {
            last = i;
            if (i == (i32)4)
                bad(i);
            }
        }
    catch (Bad e)
        {
        }
    Stdio.printf("T5 %d\n", last);
    }

void t6(void)
    {
    i32 v = (i32)1;
    try
        {
        v = (i32)2;
        bad((i32)-1);
        }
    catch (Bad e)
        {
        v = (i32)9;
        }
    Stdio.printf("T6 %d\n", v);
    }

i32 main(void)
    {
    t1();
    t2();
    t3();
    Stdio.printf("T3 all freed %d\n", gFreed);
    t4();
    t5();
    t6();
    return 0;
    }
