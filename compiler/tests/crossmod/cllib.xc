// cllib.xc — a library with two classes (#1784). class-layout.sh builds it
// again with Box changed (a field and a method more, CL_V2), and Other as it
// was.
#import "Stdio.xc"
class Box
{
    i32 v;
#if CL_V2
    i32 extra;
#endif
    void init(i32 x) { v = x; }
#if CL_V2
    i32 more(void) { return extra; }
#endif
    i32 get(void) { return v; }
}
class Other { i32 w; void init(i32 x) { w = x; } i32 twice(void) { return w * 2; } }
Box* makeBox(i32 x) { return new Box(x); }
