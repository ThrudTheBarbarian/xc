// A struct value is not passed for a class parameter (#1207).
// xtc: error "'Pt' is a struct and does not convert to the class 'Maker*'"
struct Pt { i16 x; i16 y; }
class Maker
    {
    i32 v;
    static i32 take(Maker* m) { return m == nil ? 0 : m.v; }
    }
i32 main(void)
{
    Pt p;
    p.x = (i16)1;
    return Maker.take(p);
}
