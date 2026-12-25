// refop_named_method.xc — inside a class that declares a method named
// `release`, `retain` or `delete` of one parameter, an unqualified call
// `release(x);` calls that method, as an unqualified call to any other
// method does; so does a subclass's (#1902). It used to compile as the
// reference operation on the argument. Elsewhere, and on a class without
// such a method, `release p;` and `delete p;` are still the operations.
#import "Stdio.xc"

struct Cell { u32 v; }

class A
    {
    u32 seen;
    static void f(void)
        {
        release((u32)7);                 // declared further down
        retain((u32)70000);              // a value past 0x10000 would be read as a header
        }
    static void release(u32 i)
        {
        Stdio.printf("A.release %u\n", i);
        }
    static void retain(u32 i)
        {
        Stdio.printf("A.retain %u\n", i);
        }
    void delete(u32 i)
        {
        seen = seen + i;
        Stdio.printf("A.delete %u, seen %u\n", i, seen);
        }
    void g(void)
        {
        delete((u32)3);
        delete((u32)4);
        }
    }

class B : A
    {
    static void h(void)
        {
        release((u32)9);                 // the parent's method
        }
    }

class C
    {
    void release(void)
        {
        }
    static void free(Cell* c)
        {
        delete c;                        // no one-parameter `delete` here: the operation
        }
    }

i32 main(void)
    {
    A.f();
    A* a = new A();
    a.g();
    B.h();
    Cell* c = new Cell[1];
    c[0].v = (u32)5;
    C.free(c);
    Stdio.printf("done\n");
    return 0;
    }
