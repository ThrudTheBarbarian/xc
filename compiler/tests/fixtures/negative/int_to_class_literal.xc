// A nonzero integer literal given to a class pointer is refused (#897); only
// 0 is the null pointer.
// xtc: error "'u8' does not convert to the class pointer 'Box*': write nil for no object, or '(Box*)' before the value if it really holds one"
class Box { u32 n; }
u32 take(Box* b) { return b == 0 ? 0 : 1; }
i32 main(void)
{
    return (i32)take(1);
}
