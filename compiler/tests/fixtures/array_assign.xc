// array_assign.xc — #1624. Assigning one fixed-size array to another copies
// the elements, as a struct assignment does: ints, strong and weak class
// pointers, a class's and a struct's array fields, an array of structs that
// own class pointers, a block's capture of an array of class pointers, a
// struct copied out of an array element, and a `block:` write-back capture of
// an array. The dealloc counts check that nothing is released twice and
// nothing leaks.
#import "Stdio.xc"
#import "Foundation.xc"
i32 deallocs;
class T { i32 id; void dealloc(void) { deallocs = deallocs + 1; } }
struct S { i32 n; T* t; }
struct Box { i32 tag; u16 xs[3]; }
class H { T* objs[2]; i32 nums[2]; }
T* mk(i32 id) { T* t = new T(); t.id = id; return t; }
void each(block blk i32(i32 v), i32 n) { for (i32 i = 0; i < n; i++) blk(i); }
i32 main(void)
    {
    i32 x[3]; x[0] = 1; x[1] = 2; x[2] = 3;
    i32 y[3];
    y = x; x[0] = 9;
    Stdio.printf("ints %d %d %d\n", y[0], y[1], y[2]);
    deallocs = 0;
    if (true)
        {
        T* a[2]; a[0] = mk(5); a[1] = mk(6);
        T* b[2]; b[0] = mk(7); b[1] = nil;
        b = a;
        Stdio.printf("strong copy deallocs %d\n", deallocs);
        a[0] = nil; a[1] = nil;
        Stdio.printf("b %d %d deallocs %d\n", b[0].id, b[1].id, deallocs);
        }
    Stdio.printf("strong after %d\n", deallocs);
    deallocs = 0;
    T* keep = mk(8);
    if (true)
        {
        weak:T* w1[2]; w1[0] = keep; w1[1] = nil;
        weak:T* w2[2];
        w2 = w1;
        Stdio.printf("weak %d nil %d\n", w2[0].id, w2[1] == nil);
        keep = nil;
        Stdio.printf("weak zeroed %d %d deallocs %d\n", w2[0] == nil, w1[0] == nil, deallocs);
        }
    deallocs = 0;
    if (true)
        {
        H* h = new H(); H* g = new H();
        h.objs[0] = mk(1); h.objs[1] = mk(2); h.nums[0] = 40; h.nums[1] = 41;
        g.objs = h.objs; g.nums = h.nums;
        h.objs[0] = nil;
        Stdio.printf("ivar %d %d %d %d deallocs %d\n", g.objs[0].id, g.objs[1].id, g.nums[0], g.nums[1], deallocs);
        }
    Stdio.printf("ivar after %d\n", deallocs);
    Box p; p.tag = 1; p.xs[0] = (u16)10; p.xs[1] = (u16)11; p.xs[2] = (u16)12;
    Box q; q.xs = p.xs; p.xs[1] = (u16)0;
    Stdio.printf("struct field %u %u %u\n", (u32)q.xs[0], (u32)q.xs[1], (u32)q.xs[2]);
    deallocs = 0;
    if (true)
        {
        S s1[2]; s1[0].n = 3; s1[0].t = mk(30); s1[1].n = 4; s1[1].t = mk(31);
        S s2[2];
        s2 = s1;
        s1[0].t = nil; s1[1].t = nil;
        Stdio.printf("nested %d %d %d %d deallocs %d\n", s2[0].n, s2[0].t.id, s2[1].n, s2[1].t.id, deallocs);
        }
    Stdio.printf("nested after %d\n", deallocs);
    deallocs = 0;
    if (true)
        {
        T* objs[2]; objs[0] = mk(5); objs[1] = mk(6);
        block ids i32(i32 n) = { return objs[0].id + objs[1].id + n; }
        objs[0] = nil;
        Stdio.printf("block %d deallocs %d\n", ids(0), deallocs);
        }
    Stdio.printf("block after %d\n", deallocs);
    deallocs = 0;
    if (true)
        {
        S s1[2]; s1[0].n = 3; s1[0].t = mk(40); s1[1].n = 4; s1[1].t = mk(41);
        S b2;
        b2 = s1[0];
        S c2 = s1[1];
        s1[0].t = nil; s1[1].t = nil;
        Stdio.printf("from elem %d %d deallocs %d\n", b2.t.id, c2.t.id, deallocs);
        }
    Stdio.printf("from elem after %d\n", deallocs);
    block:i32 acc[3]; acc[0] = 0; acc[1] = 0; acc[2] = 0;
    each(block i32(i32 v) { acc[v % 3] = acc[v % 3] + v; return v; }, 6);
    Stdio.printf("write-back %d %d %d\n", acc[0], acc[1], acc[2]);
    return 0;
    }
