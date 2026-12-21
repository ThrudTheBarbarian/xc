// protocol_cast_owned.xc — a cast of a call's +1 result keeps its ownership.
//
// `make()` returns a new object (+1). Cast to a protocol or to a class (a
// checked cast, plain or failable), the result is either stored, so the
// variable owns it, or used once as a temporary and released at the end of
// the statement. Each object must be freed exactly once: an extra release
// crashes, a missing one leaks, and the count at the end says which.
#import "Foundation.xc"

protocol Shape
    {
    i32 area(void);
    }

i32 gFreed;

class Square <Shape>
    {
    i32 side;
    void init(void) { side = (i32)3; }
    i32 area(void) { return side * side; }
    void dealloc(void) { gFreed = gFreed + (i32)1; }
    }

Object* make(void)
    {
    return (Object*)new Square();
    }

void stored(void)
    {
    Shape* p = (Shape*)make();
    Shape* q = (Shape* ?)make();
    Square* s = (Square*)make();
    Square* t = (Square* ?)make();
    Stdio.printf("stored %ld %ld %ld %ld\n", p.area(), q.area(), s.area(), t.area());
    }

void temporaries(void)
    {
    i32 a = ((Shape*)make()).area();
    i32 b = ((Shape* ?)make()).area();
    i32 c = ((Square*)make()).area();
    i32 d = ((Square* ?)make()).area();
    Stdio.printf("temporaries %ld %ld %ld %ld\n", a, b, c, d);
    }

i32 main(void)
    {
    stored();
    Stdio.printf("freed after stored %ld\n", gFreed);
    temporaries();
    Stdio.printf("freed after temporaries %ld\n", gFreed);
    return (i32)0;
    }
