// An integer expression returned as a class pointer is refused (#897).
// xtc: error "'u32' does not convert to the class pointer 'Box*': write nil for no object, or '(Box*)' before the value if it really holds one"
class Box { u32 n; }
u32 base = 4;
Box* make(void) { return base * (u32)2; }
i32 main(void)
{
    return make() == 0 ? 0 : 1;
}
