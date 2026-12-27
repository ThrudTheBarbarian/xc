// A private init: construction outside the class is refused (#943).
// xtc: error "'init' is private to 'Box'"
#import "Stdio.xc"

class Box
{
    private u32 v;
    private void init(u32 x) { v = x; }
    static Box* make(u32 x) { return new Box(x); }
}

i32 main(void) { Box* b = new Box((u32)1); return 0; }
