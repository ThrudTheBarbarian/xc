// A stack instance of a class that owns a raw buffer and has no Copying cannot be copied: the copy would share the buffer.
// xtc: error "Buf has no copy mechanism: copying it would share its buffer bytes. Implement Copying, or use a reference: Buf* c = &a;"
#import "Stdio.xc"
class Buf
    {
    u8* bytes;
    u32 n;
    }
i32 main(void)
{
    Buf a;
    a.n = 3;
    Buf c = a;
    Stdio.printf("%u\n", c.n);
    return 0;
}
