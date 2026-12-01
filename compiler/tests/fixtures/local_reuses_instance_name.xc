// local_reuses_instance_name.xc — a name declared as an instance held by value
// (a tensor, or a stack instance of a class) in one block, and as a class
// pointer in a later block of the same function, is two variables (#893). The
// later one used the instance's frame slot as if it were the instance, so a
// field read went to the wrong bytes: after a `try`, after a plain block, the
// other way round, and with the instance declared again after the pointer.
// readV reads the object itself, which the variable's own field reads did not
// when both went to the slot.
// Each line prints the Box objects alive, so a leak or an early free shows.
//xtc-na: xt6502 — a tensor value is wider than the 16 bytes it returns by value
#import "Stdio.xc"
#import "Error.xc"

i32 boxes;

class E <Error> { String* message(void) { return String.withCString("e"); } }

class Box
    {
    i32 v;
    i32 w;
    void init(void) { boxes = boxes + 1; }
    void dealloc(void) { boxes = boxes - 1; }
    }

class Pair
    {
    i32 a;
    i32 b;
    }

i32 readV(Box* b)
    {
    return b.v;
    }

Box* fresh(i32 v)
    {
    Box* b = new Box();
    b.v = v;
    b.w = v + 1;
    return b;
    }

Box* make(i32 v) throws
    {
    Box* b = new Box();
    b.v = v;
    b.w = v + 2;
    return b;
    }

void afterTry(bool c) throws
    {
    if (c)
        {
        tensor<f32, 2> q = new tensor<f32, 2>(2, 2);
        q[0, 0] = 3.0;
        Stdio.printf("tensor q %d\n", (i32)q[0, 0]);
        }
    try
        {
        Box* q = make(7);
        Stdio.printf("try q %d %d %d, boxes %d\n", q.v, q.w, readV(q), boxes);
        }
    catch (E e)
        {
        }
    }

void afterBlock(void)
    {
        {
        Pair q;
        q.a = 4;
        q.b = 5;
        Stdio.printf("pair q %d %d\n", q.a, q.b);
        }
        {
        Box* q = new Box();
        q.v = 11;
        q.w = 12;
        Stdio.printf("block q %d %d %d, boxes %d\n", q.v, q.w, readV(q), boxes);
        }
    }

void tensorThenBlock(void)
    {
        {
        tensor<f32, 1> q = new tensor<f32, 1>(4);
        q[1] = 6.0;
        Stdio.printf("tensor q %d\n", (i32)q[1]);
        }
        {
        Box* q = fresh(13);
        Stdio.printf("block q %d %d %d, boxes %d\n", q.v, q.w, readV(q), boxes);
        }
    }

void pointerFirst(void)
    {
        {
        Box* q = new Box();
        q.v = 21;
        Stdio.printf("pointer q %d %d, boxes %d\n", q.v, readV(q), boxes);
        }
        {
        Pair q;
        q.a = 22;
        Stdio.printf("pair q %d\n", q.a);
        }
    }

void andBack(void)
    {
    for (i32 i = 0; i < 2; i++)
        {
            {
            Pair q;
            q.a = 30 + i;
            Stdio.printf("pair q %d\n", q.a);
            }
            {
            Box* q = new Box();
            q.v = 40 + i;
            Stdio.printf("box q %d %d, boxes %d\n", q.v, readV(q), boxes);
            }
            {
            Pair q;
            q.b = 50 + i;
            Stdio.printf("pair q.b %d q.a %d\n", q.b, q.a);
            }
        }
    }

i32 main(void)
    {
    try { afterTry(true); } catch (E e) {}
    Stdio.printf("boxes %d\n", boxes);
    afterBlock();
    Stdio.printf("boxes %d\n", boxes);
    tensorThenBlock();
    Stdio.printf("boxes %d\n", boxes);
    pointerFirst();
    Stdio.printf("boxes %d\n", boxes);
    andBack();
    Stdio.printf("boxes %d\n", boxes);
    return 0;
    }
