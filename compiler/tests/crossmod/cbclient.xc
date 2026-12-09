// cbclient.xc — gives cblib a bound method, then a free function, as its
// callback. See callback-widen.sh.
#use <CbLib>
#import "Stdio.xc"
void freeFn(u8* path, i32 a, i32 b, i32 c)
    {
    Stdio.printf("free %s %d %d %d\n", path, a, b, c);
    }
class Holder : Object
    {
    void bound(u8* path, i32 a, i32 b, i32 c) { Stdio.printf("bound %s %d\n", path, a + b + c); }
    }
i32 main(void)
    {
    CbBox* box = new CbBox();
    Holder* h = new Holder();
    box.setHandler(&h.bound);
    box.fire();
    box.setHandler(&freeFn);
    Stdio.printf("set free\n");
    box.fire();
    return 0;
    }
