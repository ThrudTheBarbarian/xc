// `return f();` where f returns nothing stays allowed in a void function,
// method and block: it is the call, then the return (#1492 refuses it only
// where a value is expected).
#import "Stdio.xc"

void h(void)
    {
    Stdio.printf("h\n");
    }

void viaFunction(void)
    {
    return h();
    }

class A : Object
    {
    void f(void)
        {
        Stdio.printf("f\n");
        }
    void g(void)
        {
        return f();
        }
    }

i32 main(void)
    {
    viaFunction();
    A* a = new A();
    a.g();
    block b void(void) = { return h(); }
    b();
    return 0;
    }
