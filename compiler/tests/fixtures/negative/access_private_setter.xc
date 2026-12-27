// A property write through a private setter (#943).
// xtc: error "'setW' is private to 'Shape'"
#import "Stdio.xc"

class Shape
{
    u32 w;
    private void setW(u32 v) { w = v; }
}

i32 main(void) { Shape* s = new Shape(); s.w = (u32)3; return 0; }
