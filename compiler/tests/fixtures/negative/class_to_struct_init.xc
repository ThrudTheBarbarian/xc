// A class value does not initialise a struct (#1207), the other direction.
// xtc: error "'Maker' is a class and does not convert to the struct 'Pt'"
struct Pt { i16 x; i16 y; }
class Maker
    {
    i32 v;
    static Maker make(void) { Maker m; m.v = 3; return m; }
    }
i32 main(void)
{
    Pt p = Maker.make();
    return (i32)p.x;
}
