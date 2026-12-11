//xtc-na: m68k,xt6502 — pointers into a heap array of instances are not on these targets yet
// class_array_past_slice.xc — arrays of instances past a 1 MB class-array arena
// slice (#636), as arm9's is: several arrays, and one that alone is bigger than
// a slice, about 2.8 MB in all, which a small heap holds. Each element pointer
// holds its array, and every array is freed when its last pointer goes.
// class_array_past_arena does the same past wasm32's 4 MB slice.
#import "Stdio.xc"

u32 freed = 0;

class Cell : Object
    {
    u32 v;
    u32 pad[3];
    void dealloc(void) { freed = freed + (u32)1; }
    }

Cell* make(u32 n, u32 base)
    {
    Cell* cs = new Cell[n];
    for (u32 i = (u32)0; i < n; i = i + (u32)1)
        cs[i].v = base + i;
    return cs;
    }

i32 main(void)
    {
    // Three arrays of 0.4 MB or more, then one of 1.6 MB: past a 1 MB slice.
    Cell* a = make((u32)20000, (u32)0);
    Cell* b = make((u32)20000, (u32)100000);
    Cell* c = make((u32)20000, (u32)200000);
    Cell* d = make((u32)80000, (u32)300000);
    Cell* ka = &a[19999];
    Cell* kb = &b[5];
    Cell* kc = &c[10000];
    Cell* kd = &d[79999];
    a = nil;
    b = nil;
    c = nil;
    d = nil;
    Stdio.printf("held: freed %u, %u %u %u %u\n", freed, ka.v, kb.v, kc.v, kd.v);
    ka = nil;
    kb = nil;
    Stdio.printf("two dropped: freed %u\n", freed);
    kc = nil;
    kd = nil;
    Stdio.printf("all dropped: freed %u\n", freed);
    return 0;
    }
