// A struct value does not initialise a class pointer (#1207).
// xtc: error "'Pt' is a struct and does not convert to the class 'Maker*'"
struct Pt { i16 x; i16 y; }
class Maker { i32 v; }
i32 main(void)
{
    Pt p;
    p.x = (i16)1;
    Maker* m = p;
    return m == nil ? 0 : 1;
}
