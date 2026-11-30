// A stack instance cannot take a class reference: `c = *p;` copies the object, `Box* c` holds the reference.
// xtc: error "'c' holds a 'Box' by value and cannot take a 'Box*' reference; declare it as 'Box* c' to hold the reference, or copy the object in with 'c = *p;'"
#import "Stdio.xc"
class Box
    {
    i32 n;
    }
i32 main(void)
{
    Box* p = new Box();
    p.n = 4;
    Box c;
    c = p;
    Stdio.printf("%d\n", c.n);
    return 0;
}
