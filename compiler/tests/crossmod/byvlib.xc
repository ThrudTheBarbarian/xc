// byvlib.xc — the library of byvalue-lib.sh: a class whose methods the
// library itself reaches only through pointers.
#import "Foundation.xc"

class Counter
    {
    u32 n;
    Object* hold;
    u32 pad;
    u32 tail;
    void grow(u32 by) { if (by > (u32)100) hold = new Object(); }
    void bump(void) { grow(n); n = n + (u32)1; }
    static Counter* make(void) { Counter* c = new Counter(); c.bump(); return c; }
    }
