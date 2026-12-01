// `c = a;` of a class with a raw pointer inside a struct it holds, and no Copying, is refused.
// xtc: error "Rec has no copy mechanism: copying it would share its buffer span.base. Implement Copying, or use a reference: Rec* c = &a;"
#import "Stdio.xc"
struct Span
    {
    pointer base;
    u32 len;
    }
class Rec
    {
    Span span;
    }
i32 main(void)
{
    Rec a;
    Rec c;
    c = a;
    Stdio.printf("%u\n", c.span.len);
    return 0;
}
