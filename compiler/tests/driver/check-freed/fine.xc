// fine.xc — check-freed.sh's program with no use of a freed object: built
// with -fcheck-freed it runs to the end and prints what it should.
#import "Foundation.xc"
class Obj { u32 v; void init(u32 x) { v = x; } u32 get(void) { return v; } }
class Holder { Obj* o; }
void f(Holder* t, Obj* o) { u32 before = o.get(); t.o = new Obj(before + (u32)1); }
i32 main(void)
{
    Holder* t = new Holder();
    u32 sum = (u32)0;
    for (u32 i in 0..1000)
        {
        t.o = new Obj(i);
        f(t, t.o);
        sum = sum + t.o.get();
        }
    Stdio.printf("sum %lu\n", sum);
    return 0;
}
