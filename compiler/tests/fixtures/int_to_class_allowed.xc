// What an integer may still do with a class pointer (#897): a literal 0 is
// the null pointer in a declaration, an assignment, a return and an
// argument; an integer given to an Object slot is boxed into a Number; and
// an explicit cast reinterprets a number that really holds an object.
#import "Stdio.xc"
#import "Foundation.xc"
class Box { u32 n; void init(u32 v) { n = v; } }
Box* none(void) { return 0; }
u32 isNone(Box* b) { return b == 0 ? 1 : 0; }
i32 main(void)
{
    Box* a = 0;                   // declaration
    Box* b = new Box(7);
    b = 0;                        // assignment
    u32 r = isNone(0);            // argument
    Box* c = none();              // return
    Array* arr = new Array();
    arr.add(42);                  // boxed into a Number
    Object* o = arr.get(0);
    Box* d = new Box(9);
    u64 addr = (u64)d;
    Box* e = (Box*)addr;          // explicit cast
    Stdio.printf("%u %u %u %u %u %u\n", (u32)(a == 0 ? 1 : 0), (u32)(b == 0 ? 1 : 0), r,
                 (u32)(c == 0 ? 1 : 0), (u32)(o != 0 ? 1 : 0), e.n);
    return 0;
}
