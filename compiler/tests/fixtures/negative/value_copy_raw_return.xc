// Returning a local whose address is taken returns a copy, refused for a class with a raw pointer and no Copying.
// xtc: error "Buf has no copy mechanism: copying it would share its buffer bytes. Implement Copying, or return a reference: Buf*"
#import "Stdio.xc"
class Buf
    {
    u8* bytes;
    u32 n;
    }
Buf* seen;
Buf make(void)
{
    Buf y;
    seen = &y;
    return y;
}
i32 main(void)
{
    Buf c = make();
    Stdio.printf("%u\n", c.n);
    return 0;
}
