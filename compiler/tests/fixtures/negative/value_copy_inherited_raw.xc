// copy() inherited from an ancestor cannot copy a raw pointer the subclass adds.
// xtc: error "Big inherits copy() from Small, which does not copy the buffer extra that Big adds: override copy() in Big"
#import "Stdio.xc"
#import "Copying.xc"
class Small <Copying>
    {
    i32 v;
    Small* copy(void) { Small* c = new Small(); c.v = v; return c; }
    }
class Big : Small
    {
    u8* extra;
    }
i32 main(void)
{
    Big a;
    Big c = a;
    Stdio.printf("%d\n", c.v);
    return 0;
}
