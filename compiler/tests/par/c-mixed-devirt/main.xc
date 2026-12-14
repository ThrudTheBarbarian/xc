// The one xc file of a line with a C file: numbered per class like any
// object (#1559), so a method nothing overrides is called through its vtable.
#import "Stdio.xc"
extern i32 c_scale(i32 x);
class Shape : Object
    {
    i32 w;
    i32 area(void) { return w * w; }
    i32 tag(void) { return 1; }
    }
class Rect : Shape
    {
    i32 h;
    i32 area(void) { return w * h; }
    }
i32 total(Shape* s, i32 n)
    {
    i32 t = (i32)0;
    for (i32 i = (i32)0; i < n; i = i + (i32)1) t = t + s.tag() + s.area();
    return t;
    }
i32 once(Shape* s) { return s.tag() * (i32)7; }
i32 main(void)
    {
    Rect* r = new Rect();
    r.w = (i32)3; r.h = (i32)4;
    Shape* s = new Shape();
    s.w = (i32)5;
    Stdio.printf("%d %d %d\n", total(r, (i32)10), total(s, (i32)10), c_scale(once(s)));
    return 0;
    }
