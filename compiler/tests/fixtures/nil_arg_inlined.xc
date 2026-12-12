// nil_arg_inlined.xc — nil passed to a function or method that is inlined and
// stores its argument (#1339). The stored pointer is nil, every byte of it,
// and the object it replaced is released exactly once. nil used to arrive as
// a one-byte integer, so an inlined store wrote one byte of the pointer: the
// field read as non-nil, and through a global the stale pointer was released
// again.
#import "Stdio.xc"

u32 freed = 0;

class Obj : Object
    {
    u32 v;
    void dealloc(void) { freed = freed + (u32)1; }
    }

class Node : Object
    {
    Node* next;
    void setNext(Node* n) { next = n; }
    }

Obj* gHold;

void stash(Obj* p)
    {
    gHold = p;
    }

i32 main(void)
    {
    Node* a = new Node();
    Node* b = new Node();
    a.setNext(b);
    a.setNext(nil);
    Stdio.printf("setter: %s\n", a.next == nil ? "nil" : "NOT nil");
    Obj* o = new Obj();
    stash(o);
    o = nil;
    stash(nil);
    stash(nil);
    Stdio.printf("global: %s, freed %u\n", gHold == nil ? "nil" : "NOT nil", freed);
    return 0;
    }
