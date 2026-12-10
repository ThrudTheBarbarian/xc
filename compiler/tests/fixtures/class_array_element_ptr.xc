//xtc-na: arm9,m68k,xt6502,wasm32,win64 — pointers into a heap array of instances are arm64 and x86-64 Linux only so far
// class_array_element_ptr.xc — a strong pointer to an element of a heap
// array of instances keeps the whole array alive (#636): the runtime finds
// the array from the element's address, and counts that. Element 0 is the
// array's own address; a cast to a raw pointer gives the plain address.
#import "Stdio.xc"

u32 freed = 0;

class Cell : Object
    {
    u32 v;
    void dealloc(void) { freed = freed + (u32)1; }
    }

void show(Cell* c)
    {
    Stdio.printf("show %u\n", c.v);
    }

i32 main(void)
    {
    Cell* cs = new Cell[5];
    for (u32 i = (u32)0; i < (u32)5; i = i + (u32)1)
        cs[i].v = i * (u32)10;
    Cell* keep = &cs[3];
    Cell* zero = &cs[0];
    Stdio.printf("element 0 is the array %d, element 3 at %d\n",
                 (i32)((pointer)zero == (pointer)cs ? 1 : 0),
                 (i32)(((u8*)(pointer)keep - (u8*)(pointer)cs) == ((u8*)(pointer)&cs[1] - (u8*)(pointer)cs) * 3 ? 1 : 0));
    show(keep);
    Cell* again = keep;
    zero = nil;
    cs = nil;
    Stdio.printf("array dropped: freed %u, keep.v %u, again.v %u\n", freed, keep.v, again.v);
    keep.v = 31;
    keep = nil;
    Stdio.printf("one left: freed %u, again.v %u\n", freed, again.v);
    again = nil;
    Stdio.printf("none left: freed %u\n", freed);
    return 0;
    }
