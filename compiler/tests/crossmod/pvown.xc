// pvown.xc — a client of libPvLib with a Token and a Node of its own
// (lib-private.sh): the library's are private, so these are not
// redefinitions, and each side uses its own.
#import "Stdio.xc"
#import <PvLib>
class Token
    {
    u32 v;
    void init(u32 x) { v = x; }
    u32 value(void) { return v + (u32)100; }
    }
class Node
    {
    Token* t;
    void init(u32 x) { t = new Token(); t.init(x); }
    u32 total(void) { return t.value() * (u32)2; }
    }
i32 main(void)
{
    Node* n = new Node();
    n.init(5);
    Stdio.printf("own %u, library %u\n", n.total(), PvCount.count(5));
    return 0;
}
