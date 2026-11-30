// A by-value parameter holds its own instance, and a call returning a reference cannot be stored in it.
// xtc: error "'b' holds a 'Box' by value and cannot take a 'Box*' reference; declare it as 'Box* b' to hold the reference, or copy the object in through the pointer with '*'"
#import "Stdio.xc"
class Box
    {
    i32 n;
    }
Box* make(void)
{
    Box* b = new Box();
    b.n = 5;
    return b;
}
i32 show(Box b)
{
    b = make();
    return b.n;
}
i32 main(void)
{
    Box c;
    Stdio.printf("%d\n", show(c));
    return 0;
}
