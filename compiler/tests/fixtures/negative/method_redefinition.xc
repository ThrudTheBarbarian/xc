// A class may not define the same method twice (#1250): the second was
// taken silently, or the duplicate symbol reached the IR.
// xtc: error "Redefinition of 'A.f' with same parameter types (previously defined at"
#import "Stdio.xc"
class A : Object
    {
    i32 f(i32 x) { return x + 1; }
    i32 f(i32 y) { return y + 2; }
    }
i32 main(void)
    {
    A* a = new A();
    Stdio.printf("%d\n", a.f((i32)1));
    return 0;
    }
