// A class pointer is not returned for a struct (#1207).
// xtc: error "'Maker*' is a class and does not convert to the struct 'Pt'"
struct Pt { i16 x; i16 y; }
class Maker { i32 v; }
Pt toPt(Maker* m)
{
    return m;
}
i32 main(void)
{
    Pt p = toPt(new Maker());
    return (i32)p.x;
}
