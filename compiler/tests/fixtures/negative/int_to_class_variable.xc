// An integer variable given to a class pointer is refused (#897).
// xtc: error "'u32' does not convert to the class pointer 'Box*': write nil for no object, or '(Box*)' before the value if it really holds one"
class Box { u32 n; }
i32 main(void)
{
    u32 n = 5;
    Box* b = n;
    return b == 0 ? 0 : 1;
}
