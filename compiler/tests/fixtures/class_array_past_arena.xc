//xtc-na: arm9,m68k,xt6502 — wasm32 grows past its 4 MB slice here; arm9 (1 MB slices, a small heap under XTOS) takes class_array_past_slice
// class_array_past_arena.xc — arrays of instances past a small class-array
// arena (#636): more than wasm32's first 4 MB slice, in several arrays and one
// that alone is bigger than a slice. Each element pointer holds its array, and
// every array is freed when its last pointer goes. On the 64-bit targets the
// arena is far larger; tests/driver/class-array-past-arena.sh lowers it there.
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
    // Three arrays of 1.5 MB or more, then one of 6 MB: past a 4 MB slice.
    Cell* a = make((u32)100000, (u32)0);
    Cell* b = make((u32)100000, (u32)1000000);
    Cell* c = make((u32)100000, (u32)2000000);
    Cell* d = make((u32)400000, (u32)3000000);
    Cell* ka = &a[99999];
    Cell* kb = &b[5];
    Cell* kc = &c[50000];
    Cell* kd = &d[399999];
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
