// A method declared to return a class may not return a struct value (#1207):
// the caller read the struct's bytes as an object and crashed.
// xtc: error "'Pt' is a struct and does not convert to the class 'Maker'"
#import "Stdio.xc"
struct Pt { i16 x; i16 y; }
class Maker
    {
    i32 v;
    static Pt make(i16 x, i16 y) { Pt p; p.x = x; p.y = y; return p; }
    }
class Other
    {
    static Maker frame(i16 x) { return Maker.make(x, (i16)2); }
    }
void main(void)
    {
    Maker m = Other.frame((i16)1);
    Stdio.printf("v=%d\n", m.v);
    }
