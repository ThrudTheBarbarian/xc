//xtc-flags: expect=sema-error
// A method returning A* that returns the value of a void call: the caller
// would read whatever the result register held (#1492).
// Refused: a void value is returned from a function returning A*
#import "Stdio.xc"

class A : Object
    {
    void f(void)
        {
        }
    A* g(void)
        {
        return f();
        }
    }

i32 main(void)
    {
    A* a = new A();
    A* b = a.g();
    return b == (A*)0 ? (i32)0 : (i32)1;
    }
