// A by-value parameter the body changes is a copy, refused for a class with a raw pointer and no Copying.
// xtc: error "Buf has no copy mechanism: copying it would share its buffer bytes. Implement Copying, or take a reference: Buf* b"
#import "Stdio.xc"
class Buf
    {
    u8* bytes;
    u32 n;
    }
u32 grow(Buf b) { b.n = b.n + 1; return b.n; }
i32 main(void)
{
    Buf a;
    Stdio.printf("%u\n", grow(a));
    return 0;
}
