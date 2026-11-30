// A stack instance cannot take the reference `new` returns: the store would put it in the instance's vtable slot.
// xtc: error "'c' holds a 'Box' by value and cannot take the reference 'new' returns; declare 'Box* c = new Box();' for a heap object, or 'Box c;' alone for a stack instance, whose init() runs"
#import "Stdio.xc"
class Box
    {
    i32 n;
    void init(void) { n = 1; }
    i32 tag(void) { return 200 + n; }
    }
i32 main(void)
{
    Box c;
    c = new Box();
    Stdio.printf("%d\n", c.tag());
    return 0;
}
