// `&name` inside a method finds what a plain use of `name` finds: a local or
// parameter, then a field of the class (its own or inherited), then a global
// (#1466). Each field here has a global function, array, struct or variable of
// the same name; the method's `&` must reach the field, not the global, in
// every form (&x, &x[i], &x.f), and a parameter named like a field is the
// parameter. A plain read of x[i] and a step x++ in a method reach the field
// too. Before, `&caret` took the global function's address and the store went
// into the code; `&vals[2]`, `vals[2]` and `count++` reached the globals.
#import "Stdio.xc"

struct Pos { i32 x; i32 y; }

i32 count = 100;
i32 vals[4];
Pos pos;

void caret(void)
{
}

void put(i32* p, i32 v)
{
    p[0] = v;
}

class Box
{
    i32 caret;
    i32 count;
    i32 vals[4];
    Pos pos;

    void run(void)
    {
        put(&caret, 7);
        put(&count, 8);
        put(&vals[2], 9);
        put(&pos.y, 10);
        count++;
        Stdio.printf("read in method vals[2] %d\n", vals[2]);
    }

    void shadow(i32 caret)
    {
        put(&caret, 99);
        Stdio.printf("param %d\n", caret);
    }
}

class Inner : Box
{
    void more(void)
    {
        put(&caret, 11);
        put(&vals[1], 12);
    }
}

i32 main(void)
{
    Inner* b = new Inner();
    b.run();
    Stdio.printf("field caret %d count %d vals[2] %d pos.y %d\n", b.caret, b.count, b.vals[2], b.pos.y);
    b.shadow(5);
    Stdio.printf("field caret after shadow %d\n", b.caret);
    b.more();
    Stdio.printf("inherited caret %d vals[1] %d\n", b.caret, b.vals[1]);
    Stdio.printf("globals count %d vals[2] %d pos.y %d\n", count, vals[2], pos.y);
    return 0;
}
