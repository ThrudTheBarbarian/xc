// Node.xc — another class libPvLib keeps to itself (lib-private.sh).
#import <Token>
class Node
    {
    Token* t;
    void init(u32 x) { t = new Token(); t.init(x); }
    u32 total(void) { return t.value() + (u32)1; }
    }
